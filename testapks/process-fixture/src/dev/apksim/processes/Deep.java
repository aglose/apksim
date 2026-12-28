package dev.apksim.processes;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.os.RemoteException;
import android.util.Log;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.nio.file.Files;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** Files, databases, exceptions, a Messenger and an unannounced death across two processes. Logs as {@link MainActivity} does. */
public class Deep extends Activity {
  private static final String TAG = "Processes";
  private int passed, total;

  interface Fact { Object get() throws Exception; }

  static final class Link implements ServiceConnection {
    final BlockingQueue<Object> events = new LinkedBlockingQueue<>();
    @Override public void onServiceConnected(ComponentName n, IBinder b) { events.add(b); }
    @Override public void onServiceDisconnected(ComponentName n) { events.add("disconnected"); }
    IBinder binder() throws InterruptedException {
      for (;;) if (events.poll(60, TimeUnit.SECONDS) instanceof IBinder b) return b;
    }
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (state != null) return;
    new Thread(() -> {
      try {
        checks();
      } catch (Throwable e) {
        total++;
        Log.i(TAG, "FAIL the checks ended", e);
      }
      Log.i(TAG, "DONE " + passed + "/" + total);
    }, "checks").start();
  }

  void same(String name, Object wanted, Fact got) {
    total++;
    FutureTask<Object> task = new FutureTask<>(got::get);
    Thread t = new Thread(task, "check"); // of its own, for a call that never comes back
    t.setDaemon(true);
    t.start();
    Object g;
    try {
      g = task.get(40, TimeUnit.SECONDS);
    } catch (java.util.concurrent.ExecutionException e) {
      g = e.getCause();
    } catch (Exception e) {
      g = e;
    }
    boolean ok = wanted.equals(g);
    if (ok) passed++;
    Log.i(TAG, (ok ? "PASS " : "FAIL ") + name + (ok ? "" : ": " + g + ", not " + wanted));
  }

  static String ask(IBinder b, String what) throws RemoteException {
    Parcel in = Parcel.obtain(), out = Parcel.obtain();
    try {
      in.writeString(what);
      b.transact(DeepService.ASK, in, out, 0);
      out.readException();
      return out.readString();
    } finally {
      in.recycle();
      out.recycle();
    }
  }

  static String callBack(IBinder b, IBinder self, int depth) throws RemoteException {
    Parcel in = Parcel.obtain(), out = Parcel.obtain();
    try {
      in.writeStrongBinder(self);
      in.writeInt(depth);
      b.transact(DeepService.CALL_BACK, in, out, 0);
      out.readException();
      return out.readString();
    } finally {
      in.recycle();
      out.recycle();
    }
  }

  static String fromFile(IBinder b, String name) throws Exception {
    Parcel in = Parcel.obtain(), out = Parcel.obtain();
    in.writeString(name);
    b.transact(DeepService.FILE, in, out, 0);
    out.readException();
    try (var f = out.readTypedObject(ParcelFileDescriptor.CREATOR); var s = new FileInputStream(f.getFileDescriptor())) {
      return new String(s.readAllBytes());
    }
  }

  static String toFile(IBinder b, ParcelFileDescriptor f) throws Exception {
    Parcel in = Parcel.obtain(), out = Parcel.obtain();
    in.writeTypedObject(f, 0);
    f.close();
    b.transact(DeepService.READ, in, out, 0);
    out.readException();
    return out.readString();
  }

  static String thrown(Fact f) throws Exception {
    try {
      return "returned " + f.get();
    } catch (RuntimeException e) {
      return e.getClass().getSimpleName() + ": " + e.getMessage();
    }
  }

  String file(String name) throws Exception { return new String(Files.readAllBytes(getFileStreamPath(name).toPath())); }

  IBinder remote() throws Exception {
    Link link = new Link();
    bindService(new Intent(this, DeepService.class), link, BIND_AUTO_CREATE);
    return link.binder();
  }

  void checks() throws Exception {
    Log.i(TAG, "KEPT " + DeepService.rows(this, null)); // what an earlier launch wrote, in both processes
    IBinder remote = remote();
    same("a SecurityException comes back", "SecurityException: not you", () -> thrown(() -> ask(remote, "throw security")));
    same("an IllegalStateException too", "IllegalStateException: not now", () -> thrown(() -> ask(remote, "throw state")));
    same("and the process goes on", false, () -> ask(remote, "pid").equals(String.valueOf(Process.myPid())));

    if (getIntent().getBooleanExtra("crash", false)) {
      runOnUiThread(() -> { throw new IllegalStateException("as asked"); });
      return;
    }

    same("a provider client calls the other process", ask(remote, "pid"), () -> {
      try (var client = getContentResolver().acquireContentProviderClient(getPackageName() + ".remote")) {
        return client.call("fact", "pid", null).getString("answer");
      }
    });

    for (String name : fileList()) if (name.startsWith("deep-")) deleteFile(name);
    same("a file :remote opens", "open", () -> ask(remote, "open deep-a"));
    same("is there before anything is written", "", () -> file("deep-a"));
    same("what it appends", "written", () -> ask(remote, "append one"));
    same("is read here while it is open", "one", () -> file("deep-a"));
    try (var mine = new FileOutputStream(getFileStreamPath("deep-a"), true)) {
      mine.write("two".getBytes());
      same("appending from both", "written", () -> ask(remote, "append three"));
      mine.write("four".getBytes());
    }
    same("keeps every write, in order", "onetwothreefour", () -> file("deep-a"));
    same("a ParcelFileDescriptor from there", "onetwothreefour", () -> fromFile(remote, "deep-a"));
    same("and one from here", "onetwothreefour",
        () -> toFile(remote, ParcelFileDescriptor.open(getFileStreamPath("deep-a"), ParcelFileDescriptor.MODE_READ_ONLY)));
    same("a file deleted here", true, () -> deleteFile("deep-a"));
    same("is not listed there", "[]", () -> ask(remote, "list deep-"));
    same("and is still written to there", "written", () -> ask(remote, "append five"));
    ask(remote, "close");
    same("which makes no file", "[]", () -> ask(remote, "list deep-"));
    try (var out = openFileOutput("deep-b", MODE_PRIVATE)) { out.write('b'); }
    same("a file renamed here", true, () -> getFileStreamPath("deep-b").renameTo(getFileStreamPath("deep-c")));
    same("has its new name there", "[deep-c]", () -> ask(remote, "list deep-"));
    same("a file deleted there", "true", () -> ask(remote, "delete deep-c"));
    same("is gone here", false, () -> getFileStreamPath("deep-c").exists());

    DeepService.rows(this, "here");
    same("a row written here is read there, and one written there", true, () -> ask(remote, "rows there").endsWith("here there"));
    same("is read here", true, () -> DeepService.rows(this, null).endsWith("here there"));

    Link link = new Link();
    bindService(new Intent(this, DeepService.class).setAction("messenger"), link, BIND_AUTO_CREATE);
    Messenger there = new Messenger(link.binder());
    HandlerThread looper = new HandlerThread("replies");
    looper.start();
    BlockingQueue<String> replies = new LinkedBlockingQueue<>();
    Messenger back = new Messenger(new Handler(looper.getLooper()) {
      @Override public void handleMessage(Message m) { replies.add(m.what + " " + m.arg1); }
    });
    same("a Messenger's reply", "4 42", () -> {
      Message m = Message.obtain(null, 3, 21, 0);
      m.replyTo = back;
      there.send(m);
      return String.valueOf(replies.poll(30, TimeUnit.SECONDS));
    });
    looper.quitSafely();

    BlockingQueue<Boolean> death = new LinkedBlockingQueue<>();
    remote.linkToDeath(new IBinder.DeathRecipient() {
      @Override public void binderDied() { death.add(false); }
      @Override public void binderDied(IBinder who) { death.add(who == remote); }
    }, 0);
    CountDownLatch died = new CountDownLatch(1);
    same("binderDied of a binder that was never called", true, () -> {
      there.getBinder().linkToDeath(died::countDown, 0);
      try { remote.transact(DeepService.KILL, Parcel.obtain(), Parcel.obtain(), 0); } catch (android.os.DeadObjectException expected) { }
      return died.await(30, TimeUnit.SECONDS);
    });
    same("binderDied identifies the dead proxy", true, () -> death.poll(10, TimeUnit.SECONDS));
    same("a call to what died", "DeadObjectException", () -> {
      try { return ask(remote, "pid"); } catch (RemoteException e) { return e.getClass().getSimpleName(); }
    });
    same("linkToDeath of what died", "DeadObjectException", () -> {
      try { remote.linkToDeath(() -> {}, 0); return "linked"; } catch (RemoteException e) { return e.getClass().getSimpleName(); }
    });
  }
}
