package dev.apksim.ipc;

import android.app.Activity;
import android.app.Application;
import android.app.Service;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.ContentProvider;
import android.content.ContentProviderClient;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Parcelable;
import android.os.PersistableBundle;
import android.os.RemoteException;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** Shared DEX packaged as Alpha, Beta, Gamma to verify in-JVM Services, Binder IPC, Providers, Broadcasts, and Jobs. */
public class IpcApp extends Activity {
  private static final String ALPHA = "dev.apksim.ipcalpha";
  private static final String BETA = "dev.apksim.ipcbeta";
  private static final String GAMMA = "dev.apksim.ipcgamma";

  private static final int TX_ECHO = IBinder.FIRST_CALL_TRANSACTION + 1;
  private static final int TX_BENCH = IBinder.FIRST_CALL_TRANSACTION + 2;
  private static final int TX_ONEWAY = IBinder.FIRST_CALL_TRANSACTION + 3;
  private static final int TX_PIPE = IBinder.FIRST_CALL_TRANSACTION + 4;
  private static final int TX_CALLBACK = IBinder.FIRST_CALL_TRANSACTION + 10;

  private static final Handler MAIN = new Handler(Looper.getMainLooper());

  // Per-package (per-ClassLoader) state.
  private static volatile IpcApp active;
  private static volatile String workerState = "idle";
  private static volatile int workerStarts;
  private static volatile int onewayCount;
  private static volatile String lastOneway = "none";
  private static volatile int manifestRxCount;
  private static volatile String lastManifestRx = "none";
  private static final List<String> ranJobs = Collections.synchronizedList(new ArrayList<>());
  private static volatile boolean jobAppOk = true;

  private String me, nextPkg, otherPkg;
  private TextView status, rxStatus;
  private IBinder boundEcho;
  private ServiceConnection echoConn;
  private int dynExpCount, dynNotExpCount;
  private String lastDynExp = "none";
  private BroadcastReceiver expReceiver, notExpReceiver, noteReceiver;

  private static String shortName(String pkg) {
    if (ALPHA.equals(pkg)) return "alpha";
    if (BETA.equals(pkg)) return "beta";
    if (GAMMA.equals(pkg)) return "gamma";
    return pkg.substring(pkg.lastIndexOf('.') + 1);
  }

  private static String nextOf(String pkg) {
    if (ALPHA.equals(pkg)) return BETA;
    if (BETA.equals(pkg)) return GAMMA;
    return ALPHA;
  }

  private static String otherOf(String pkg) {
    if (ALPHA.equals(pkg)) return GAMMA;
    if (BETA.equals(pkg)) return ALPHA;
    return BETA;
  }

  private static Button compactButton(Activity a, String text, View.OnClickListener action) {
    Button b = new Button(a);
    b.setAllCaps(false);
    b.setText(text);
    b.setTextSize(10f);
    b.setMinHeight(0);
    b.setMinimumHeight(0);
    b.setPadding(5, 5, 5, 5);
    b.setOnClickListener(action);
    return b;
  }

  private static void addRow(Activity a, LinearLayout parent, String leftLabel, View.OnClickListener leftAction,
      String rightLabel, View.OnClickListener rightAction) {
    LinearLayout row = new LinearLayout(a);
    row.setOrientation(LinearLayout.HORIZONTAL);
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
    row.addView(compactButton(a, leftLabel, leftAction), lp);
    if (rightLabel != null) row.addView(compactButton(a, rightLabel, rightAction), lp);
    parent.addView(row);
  }

  private static void notifyRx() {
    IpcApp a = active;
    if (a != null) MAIN.post(a::updateRx);
  }

  private void updateRx() {
    if (rxStatus == null) return;
    String jobs;
    synchronized (ranJobs) {
      jobs = ranJobs.isEmpty() ? "none" : String.join(",", ranJobs);
    }
    rxStatus.setText(me + " rx svc=" + workerState + " ow=" + onewayCount + ":" + lastOneway
        + " bcE=" + dynExpCount + ":" + lastDynExp + " bcN=" + dynNotExpCount
        + " bcM=" + manifestRxCount + ":" + lastManifestRx + " jobs=" + jobs + " jOk=" + jobAppOk);
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    active = this;
    String pkg = getPackageName();
    me = shortName(pkg);
    nextPkg = nextOf(pkg);
    otherPkg = otherOf(pkg);

    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    layout.setPadding(6, 4, 6, 4);

    status = new TextView(this);
    status.setTextSize(10f);
    status.setText(me + " ready uid=" + getApplicationInfo().uid
        + " pOrder=" + (App.providerCreated && App.providerBeforeApp));
    layout.addView(status);

    rxStatus = new TextView(this);
    rxStatus.setTextSize(10f);
    layout.addView(rxStatus);
    updateRx();

    expReceiver = new BroadcastReceiver() {
      @Override public void onReceive(Context context, Intent intent) {
        dynExpCount++;
        lastDynExp = String.valueOf(intent.getStringExtra("from"));
        updateRx();
      }
    };
    IntentFilter expFilter = new IntentFilter("dev.apksim.ipc.BC_GLOBAL");
    expFilter.addAction("dev.apksim.ipc.BC_PKG");
    registerReceiver(expReceiver, expFilter, Context.RECEIVER_EXPORTED);

    notExpReceiver = new BroadcastReceiver() {
      @Override public void onReceive(Context context, Intent intent) {
        dynNotExpCount++;
        updateRx();
      }
    };
    registerReceiver(notExpReceiver, new IntentFilter("dev.apksim.ipc.BC_GLOBAL"), Context.RECEIVER_NOT_EXPORTED);

    noteReceiver = new BroadcastReceiver() {
      @Override public void onReceive(Context context, Intent intent) {
        Bundle extras = getResultExtras(true);
        extras.setClassLoader(IpcApp.class.getClassLoader());
        Note note = extras.getParcelable("note");
        extras.putParcelable("note", new Note(note.text + "+" + me));
      }
    };
    registerReceiver(noteReceiver, new IntentFilter("dev.apksim.ipc.BC_NOTE"), Context.RECEIVER_EXPORTED);

    addRow(this, layout,
        me + " BindNext", v -> doBindNext(),
        me + " Bench", v -> doBench());

    addRow(this, layout,
        me + " OnewayPfd", v -> doOnewayAndPfd(),
        me + " BindPriv", v -> doBindPrivate());

    addRow(this, layout,
        me + " SvcStart", v -> {
          ComponentName cn = startService(new Intent()
              .setComponent(new ComponentName(nextPkg, WorkerService.class.getName()))
              .putExtra("cmd", "go-" + me));
          status.setText(me + " svcStart=" + (cn == null ? "null" : shortName(cn.getPackageName())));
        },
        me + " SvcStop", v -> {
          boolean stopped = stopService(new Intent()
              .setComponent(new ComponentName(nextPkg, WorkerService.class.getName())));
          status.setText(me + " svcStop=" + stopped);
        });

    addRow(this, layout,
        me + " ProvPub", v -> doPublicProvider(),
        me + " ProvPriv", v -> doPrivateProvider());

    addRow(this, layout,
        me + " GrantOther", v -> {
          Uri uri = Uri.parse("content://" + getPackageName() + ".private/item/1");
          grantUriPermission(otherPkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
          status.setText(me + " granted=" + shortName(otherPkg));
        },
        me + " RevokeOther", v -> {
          Uri uri = Uri.parse("content://" + getPackageName() + ".private/item/1");
          revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
          status.setText(me + " revoked=" + shortName(otherPkg));
        });

    addRow(this, layout,
        me + " IntentGrant", v -> {
          Uri uri = Uri.parse("content://" + getPackageName() + ".private/item/2");
          startActivity(new Intent()
              .setComponent(new ComponentName(nextPkg, GrantScreen.class.getName()))
              .setData(uri)
              .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
        },
        me + " BcAll", v -> {
          sendBroadcast(new Intent("dev.apksim.ipc.BC_GLOBAL").putExtra("from", me));
          status.setText(me + " sent=bcAll");
        });

    addRow(this, layout,
        me + " BcPkg", v -> {
          sendBroadcast(new Intent("dev.apksim.ipc.BC_PKG").setPackage(nextPkg).putExtra("from", me + "-pkg"));
          status.setText(me + " sent=bcPkg");
        },
        me + " BcMan", v -> {
          sendBroadcast(new Intent()
              .setComponent(new ComponentName(nextPkg, ManifestReceiver.class.getName()))
              .putExtra("from", me + "-man"));
          status.setText(me + " sent=bcMan");
        });

    addRow(this, layout,
        me + " SchedJobs", v -> doScheduleJobs(),
        me + " Perms", v -> doPermissions());

    addRow(this, layout,
        me + " CallNote", v -> doCallNote(false),
        me + " ClientNote", v -> doCallNote(true));

    addRow(this, layout,
        me + " Token", v -> startActivityForResult(tokenScreen(NormalScreen.class), 1),
        me + " SigToken", v -> startActivityForResult(tokenScreen(SignatureScreen.class), 2));

    addRow(this, layout,
        me + " Unasked", v -> startActivityForResult(tokenScreen(UnaskedScreen.class), 3),
        me + " BcNote", v -> doOrderedNote());

    setContentView(layout);
  }

  @Override protected void onDestroy() {
    if (expReceiver != null) try { unregisterReceiver(expReceiver); } catch (Exception ignored) { }
    if (notExpReceiver != null) try { unregisterReceiver(notExpReceiver); } catch (Exception ignored) { }
    if (noteReceiver != null) try { unregisterReceiver(noteReceiver); } catch (Exception ignored) { }
    if (echoConn != null) try { unbindService(echoConn); } catch (Exception ignored) { }
    if (active == this) active = null;
    super.onDestroy();
  }

  private void doBindNext() {
    echoConn = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder service) {
        boundEcho = service;
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
          data.writeString("hi-" + me);
          service.transact(TX_ECHO, data, reply, 0);
          status.setText(me + " " + reply.readString());
        } catch (RemoteException e) {
          status.setText(me + " echoErr=" + e);
        } finally {
          data.recycle();
          reply.recycle();
        }
      }

      @Override public void onServiceDisconnected(ComponentName name) {
        boundEcho = null;
      }
    };
    boolean ok = bindService(new Intent().setComponent(new ComponentName(nextPkg, EchoService.class.getName())),
        echoConn, Context.BIND_AUTO_CREATE);
    if (!ok) status.setText(me + " bindNext=false");
  }

  private void doBench() {
    IBinder b = boundEcho;
    if (b == null) {
      status.setText(me + " bench=unbound");
      return;
    }
    new Thread(() -> {
      long t0 = System.nanoTime();
      try {
        for (int i = 0; i < 1000; i++) {
          Parcel data = Parcel.obtain();
          Parcel reply = Parcel.obtain();
          try {
            data.writeInt(i);
            b.transact(TX_BENCH, data, reply, 0);
            int got = reply.readInt();
            if (got != i + 1) throw new AssertionError("expected " + (i + 1) + " got " + got);
          } finally {
            data.recycle();
            reply.recycle();
          }
        }
        long elapsed = System.nanoTime() - t0;
        String us = String.format(Locale.US, "%.2f", elapsed / 1_000_000.0);
        MAIN.post(() -> status.setText(me + " bench=1000 meanUs=" + us));
      } catch (Throwable t) {
        MAIN.post(() -> status.setText(me + " benchErr=" + t));
      }
    }, "ipc-bench").start();
  }

  private void doOnewayAndPfd() {
    IBinder b = boundEcho;
    if (b == null) {
      status.setText(me + " owpfd=unbound");
      return;
    }
    new Thread(() -> {
      try {
        CountDownLatch cbLatch = new CountDownLatch(1);
        AtomicReference<String> cbGot = new AtomicReference<>("none");
        Binder callback = new Binder() {
          @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
            if (code == TX_CALLBACK) {
              String note = data.readString();
              int uid = Binder.getCallingUid();
              cbGot.set("cb:" + note + ":uid=" + uid);
              reply.writeString("ack-" + me);
              cbLatch.countDown();
              return true;
            }
            return false;
          }
        };
        Parcel owData = Parcel.obtain();
        try {
          owData.writeString("ping-" + me);
          owData.writeStrongBinder(callback);
          if (!b.transact(TX_ONEWAY, owData, null, IBinder.FLAG_ONEWAY)) {
            throw new IOException("oneway returned false");
          }
        } finally {
          owData.recycle();
        }
        if (!cbLatch.await(3, TimeUnit.SECONDS)) throw new IOException("callback timeout");

        ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
        try (FileOutputStream fos = new FileOutputStream(pipe[1].getFileDescriptor())) {
          fos.write(("pipe-" + me).getBytes(StandardCharsets.UTF_8));
        } finally {
          pipe[1].close();
        }
        String pfdReply;
        Parcel pData = Parcel.obtain();
        Parcel pReply = Parcel.obtain();
        try {
          pipe[0].writeToParcel(pData, 0);
          b.transact(TX_PIPE, pData, pReply, 0);
          pfdReply = pReply.readString();
        } finally {
          pipe[0].close();
          pData.recycle();
          pReply.recycle();
        }
        String out = me + " owpfd=ok pfd=" + pfdReply + " " + cbGot.get();
        MAIN.post(() -> status.setText(out));
      } catch (Throwable t) {
        MAIN.post(() -> status.setText(me + " owpfdErr=" + t));
      }
    }, "ipc-owpfd").start();
  }

  private void doBindPrivate() {
    try {
      boolean ok = bindService(new Intent().setComponent(new ComponentName(nextPkg, PrivateService.class.getName())),
          new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName name, IBinder service) {}
            @Override public void onServiceDisconnected(ComponentName name) {}
          }, Context.BIND_AUTO_CREATE);
      status.setText(me + " privSvc=ALLOWED:" + ok);
    } catch (SecurityException e) {
      status.setText(me + " privSvc=denied");
    }
  }

  private void doPublicProvider() {
    try {
      Uri base = Uri.parse("content://" + nextPkg + ".public/items");
      ContentValues cv = new ContentValues();
      cv.put("k", "from-" + me);
      cv.put("v", "val-" + me);
      Uri inserted = getContentResolver().insert(base, cv);
      int rows = 0;
      int qUid = -1;
      try (Cursor c = getContentResolver().query(base, null, null, null, null)) {
        if (c != null) {
          rows = c.getCount();
          if (c.moveToLast()) qUid = c.getInt(2);
        }
      }
      String fileText;
      try (ParcelFileDescriptor pfd = getContentResolver().openFileDescriptor(base, "r");
           FileInputStream fis = new FileInputStream(pfd.getFileDescriptor())) {
        fileText = readAll(fis);
      }
      status.setText(me + " pub=ok ins=" + (inserted != null) + " rows=" + rows
          + " qUid=" + qUid + " file=" + fileText);
    } catch (Throwable t) {
      status.setText(me + " pubErr=" + t);
    }
  }

  private void doPrivateProvider() {
    Uri uri = Uri.parse("content://" + nextPkg + ".private/item/1");
    try (Cursor c = getContentResolver().query(uri, null, null, null, null)) {
      String val = c != null && c.moveToFirst() ? c.getString(1) : "empty";
      status.setText(me + " privProv=ok:" + val);
    } catch (SecurityException e) {
      status.setText(me + " privProv=denied");
    } catch (Throwable t) {
      status.setText(me + " privProvErr=" + t);
    }
  }

  private void doScheduleJobs() {
    JobScheduler defJs = getSystemService(JobScheduler.class);
    boolean nsOk = defJs.getNamespace() == null;
    JobScheduler syncJs = defJs.forNamespace("sync");
    nsOk = nsOk && "sync".equals(syncJs.getNamespace());
    ComponentName svc = new ComponentName(this, SyncJobService.class);

    PersistableBundle bAuto = new PersistableBundle();
    bAuto.putString("tag", "auto");
    defJs.schedule(new JobInfo.Builder(103, svc).setMinimumLatency(0).setExtras(bAuto).build());

    PersistableBundle bDef = new PersistableBundle();
    bDef.putString("tag", "def");
    defJs.schedule(new JobInfo.Builder(101, svc).setRequiresCharging(true).setExtras(bDef).build());

    PersistableBundle bSync = new PersistableBundle();
    bSync.putString("tag", "sync");
    syncJs.schedule(new JobInfo.Builder(102, svc).setRequiresCharging(true).setExtras(bSync).build());

    status.setText(me + " sched=ok nsOk=" + nsOk
        + " def=" + defJs.getAllPendingJobs().size()
        + " sync=" + syncJs.getAllPendingJobs().size());
  }

  /** Binding the next app's services: one behind a normal permission, a signature one, and one only the system holds. */
  private void doPermissions() {
    String next = shortName(nextPkg).toUpperCase(Locale.ROOT);
    status.setText(me + " perms normal=" + binds(NormalService.class) + " signature=" + binds(SignatureService.class)
        + " system=" + binds(SystemService.class)
        + " self=" + (checkSelfPermission("dev.apksim.ipc.SIGNATURE_" + next) == PackageManager.PERMISSION_GRANTED));
  }

  private String binds(Class<?> service) {
    ServiceConnection c = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder b) {}
      @Override public void onServiceDisconnected(ComponentName name) {}
    };
    try {
      boolean ok = bindService(new Intent().setComponent(new ComponentName(nextPkg, service.getName())), c, BIND_AUTO_CREATE);
      unbindService(c);
      return ok ? "yes" : "no";
    } catch (SecurityException e) {
      return "denied";
    }
  }

  /** ContentResolver.call, or a ContentProviderClient's, with this app's Parcelable and binder there and theirs back. */
  private void doCallNote(boolean client) {
    try {
      Bundle extras = new Bundle();
      extras.putParcelable("note", new Note("hi-" + me));
      extras.putBinder("token", new Token());
      Uri uri = Uri.parse("content://" + nextPkg + ".public");
      Bundle answer;
      if (client) {
        try (ContentProviderClient c = getContentResolver().acquireContentProviderClient(uri)) {
          answer = c.call("note", null, extras);
        }
      } else {
        answer = getContentResolver().call(uri, "note", null, extras);
      }
      answer.setClassLoader(getClassLoader());
      Note note = answer.getParcelable("note");
      status.setText(me + (client ? " client" : " call") + "=" + note.text + " theirs=" + Token.ask(answer.getBinder("token")));
    } catch (Throwable t) {
      status.setText(me + " callErr=" + t);
    }
  }

  /** An ordered broadcast whose result extras hold a Parcelable that every app has its own class of. */
  private void doOrderedNote() {
    Bundle extras = new Bundle();
    extras.putParcelable("note", new Note("hi"));
    sendOrderedBroadcast(new Intent("dev.apksim.ipc.BC_NOTE"), null, new BroadcastReceiver() {
      @Override public void onReceive(Context context, Intent intent) {
        Bundle result = getResultExtras(true);
        result.setClassLoader(IpcApp.class.getClassLoader());
        Note note = result.getParcelable("note");
        status.setText(me + " ordered=" + note.text + ".");
      }
    }, null, RESULT_OK, null, extras);
  }

  private Intent tokenScreen(Class<?> screen) {
    Bundle b = new Bundle();
    b.putBinder("token", new Token());
    return new Intent().setComponent(new ComponentName(nextPkg, screen.getName())).putExtras(b);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    status.setText(me + " token" + request + "=" + (result != RESULT_OK || data == null ? "cancelled"
        : Token.ask(data.getExtras().getBinder("token"))));
  }

  /** A binder that says which uid calls it, and which one it runs as itself. */
  static final class Token extends Binder {
    @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
      if (code != TX_CALLBACK) return false;
      int caller = Binder.getCallingUid();
      long id = Binder.clearCallingIdentity();
      reply.writeString(caller + ">" + Binder.getCallingUid());
      Binder.restoreCallingIdentity(id);
      return true;
    }

    static String ask(IBinder token) {
      Parcel data = Parcel.obtain();
      Parcel reply = Parcel.obtain();
      try {
        token.transact(TX_CALLBACK, data, reply, 0);
        return reply.readString();
      } catch (RemoteException e) {
        return e.toString();
      } finally {
        data.recycle();
        reply.recycle();
      }
    }
  }

  /** Each app has its own copy of this class. */
  public static final class Note implements Parcelable {
    final String text;

    Note(String text) {
      this.text = text;
    }

    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) { out.writeString(text); }

    public static final Creator<Note> CREATOR = new Creator<>() {
      @Override public Note createFromParcel(Parcel in) { return new Note(in.readString()); }
      @Override public Note[] newArray(int n) { return new Note[n]; }
    };
  }

  private static String readAll(FileInputStream fis) throws IOException {
    byte[] buf = new byte[512];
    int n, total = 0;
    while ((n = fis.read(buf, total, buf.length - total)) > 0) total += n;
    return new String(buf, 0, total, StandardCharsets.UTF_8);
  }

  public static final class App extends Application {
    static volatile App instance;
    static volatile boolean providerCreated;
    static volatile boolean providerBeforeApp;
    static volatile boolean appCreated;

    @Override public void onCreate() {
      super.onCreate();
      instance = this;
      appCreated = true;
    }
  }

  public static final class EchoService extends Service {
    private final Binder binder = new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
        switch (code) {
          case TX_ECHO: {
            String msg = data.readString();
            int callingUid = Binder.getCallingUid();
            long token = Binder.clearCallingIdentity();
            int clearedUid = Binder.getCallingUid();
            Binder.restoreCallingIdentity(token);
            int restoredUid = Binder.getCallingUid();
            reply.writeString("echo:" + shortName(getPackageName()) + ":" + msg
                + ":uid=" + callingUid + ":clr=" + clearedUid + ":rst=" + restoredUid);
            return true;
          }
          case TX_BENCH: {
            reply.writeInt(data.readInt() + 1);
            return true;
          }
          case TX_ONEWAY: {
            String note = data.readString();
            IBinder cb = data.readStrongBinder();
            onewayCount++;
            lastOneway = note;
            notifyRx();
            if (cb != null) {
              Parcel cd = Parcel.obtain();
              Parcel cr = Parcel.obtain();
              try {
                cd.writeString(note + "->" + shortName(getPackageName()));
                cb.transact(TX_CALLBACK, cd, cr, 0);
              } catch (RemoteException ignored) {
              } finally {
                cd.recycle();
                cr.recycle();
              }
            }
            return true;
          }
          case TX_PIPE: {
            ParcelFileDescriptor pfd = ParcelFileDescriptor.CREATOR.createFromParcel(data);
            try (FileInputStream fis = new FileInputStream(pfd.getFileDescriptor())) {
              reply.writeString("pfd:" + readAll(fis));
            } catch (IOException e) {
              reply.writeString("pfdErr:" + e);
            } finally {
              try { pfd.close(); } catch (IOException ignored) { }
            }
            return true;
          }
          default:
            return false;
        }
      }
    };

    @Override public IBinder onBind(Intent intent) {
      return binder;
    }
  }

  public static class NormalService extends Service {
    @Override public IBinder onBind(Intent intent) { return new Binder(); }
  }

  public static final class SignatureService extends NormalService {}

  public static final class SystemService extends NormalService {}

  /** Says who the binder in its intent takes it for, and gives one of its own back. */
  public static class NormalScreen extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      String me = shortName(getPackageName());
      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      TextView tv = new TextView(this);
      tv.setTextSize(10f);
      tv.setText(me + " " + getClass().getSimpleName() + " token=" + Token.ask(getIntent().getExtras().getBinder("token")));
      layout.addView(tv);
      layout.addView(compactButton(this, me + " Return", v -> {
        Bundle b = new Bundle();
        b.putBinder("token", new Token());
        setResult(RESULT_OK, new Intent().putExtras(b));
        finish();
      }));
      setContentView(layout);
    }
  }

  public static final class SignatureScreen extends NormalScreen {}

  public static final class UnaskedScreen extends NormalScreen {}

  public static final class PrivateService extends Service {
    @Override public IBinder onBind(Intent intent) {
      return new Binder();
    }
  }

  public static final class WorkerService extends Service {
    @Override public int onStartCommand(Intent intent, int flags, int startId) {
      workerStarts++;
      String cmd = intent == null ? "null" : String.valueOf(intent.getStringExtra("cmd"));
      workerState = "started:" + cmd + ":" + workerStarts;
      notifyRx();
      return START_NOT_STICKY;
    }

    @Override public void onDestroy() {
      workerState = "stopped:" + workerStarts;
      notifyRx();
      super.onDestroy();
    }

    @Override public IBinder onBind(Intent intent) {
      return null;
    }
  }

  public static final class PublicProvider extends ContentProvider {
    private final List<String[]> rows = Collections.synchronizedList(new ArrayList<>());

    @Override public boolean onCreate() {
      App.providerCreated = true;
      App.providerBeforeApp = !App.appCreated;
      rows.add(new String[]{"seed", "from-" + shortName(getContext().getPackageName())});
      return true;
    }

    @Override public Cursor query(Uri uri, String[] proj, String sel, String[] args, String sort) {
      int callingUid = Binder.getCallingUid();
      MatrixCursor cursor = new MatrixCursor(new String[]{"k", "v", "uid"});
      synchronized (rows) {
        for (String[] r : rows) cursor.addRow(new Object[]{r[0], r[1], callingUid});
      }
      return cursor;
    }

    @Override public Uri insert(Uri uri, ContentValues values) {
      String k = values.getAsString("k");
      String v = values.getAsString("v");
      rows.add(new String[]{k, v});
      return Uri.withAppendedPath(uri, k);
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
      try {
        File f = new File(getContext().getCacheDir(), "pub.txt");
        try (FileOutputStream fos = new FileOutputStream(f)) {
          fos.write(("file-" + shortName(getContext().getPackageName()) + ":uid=" + Binder.getCallingUid())
              .getBytes(StandardCharsets.UTF_8));
        }
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY);
      } catch (IOException e) {
        throw new FileNotFoundException(e.getMessage());
      }
    }

    @Override public Bundle call(String method, String arg, Bundle extras) {
      extras.setClassLoader(getClass().getClassLoader());
      Note note = extras.getParcelable("note");
      Bundle answer = new Bundle();
      answer.putParcelable("note", new Note(note.text + "@" + shortName(getContext().getPackageName())
          + " mine=" + Token.ask(extras.getBinder("token"))));
      answer.putBinder("token", new Token());
      return answer;
    }

    @Override public String getType(Uri uri) { return "vnd.android.cursor.dir/items"; }
    @Override public int delete(Uri uri, String sel, String[] args) { return 0; }
    @Override public int update(Uri uri, ContentValues v, String sel, String[] args) { return 0; }
  }

  public static final class PrivateProvider extends ContentProvider {
    @Override public boolean onCreate() { return true; }

    @Override public Cursor query(Uri uri, String[] proj, String sel, String[] args, String sort) {
      MatrixCursor cursor = new MatrixCursor(new String[]{"k", "v"});
      cursor.addRow(new Object[]{"secret",
          "priv-" + shortName(getContext().getPackageName()) + ":" + uri.getLastPathSegment()
              + ":uid=" + Binder.getCallingUid()});
      return cursor;
    }

    @Override public String getType(Uri uri) { return "vnd.android.cursor.item/secret"; }
    @Override public Uri insert(Uri uri, ContentValues v) { return null; }
    @Override public int delete(Uri uri, String sel, String[] args) { return 0; }
    @Override public int update(Uri uri, ContentValues v, String sel, String[] args) { return 0; }
  }

  public static final class GrantScreen extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      String me = shortName(getPackageName());
      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      layout.setPadding(6, 4, 6, 4);
      TextView tv = new TextView(this);
      tv.setTextSize(10f);
      Uri data = getIntent().getData();
      try (Cursor c = getContentResolver().query(data, null, null, null, null)) {
        String val = c != null && c.moveToFirst() ? c.getString(1) : "empty";
        tv.setText(me + " grantScreen=ok:" + val);
      } catch (Throwable t) {
        tv.setText(me + " grantScreen=err:" + t);
      }
      layout.addView(tv);
      layout.addView(compactButton(this, me + " GrantClose", v -> finish()));
      setContentView(layout);
    }
  }

  public static final class ManifestReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
      manifestRxCount++;
      lastManifestRx = String.valueOf(intent.getStringExtra("from"));
      notifyRx();
    }
  }

  public static final class SyncJobService extends JobService {
    @Override public boolean onStartJob(JobParameters params) {
      String tag = params.getExtras().getString("tag", "none");
      boolean ok = getApplication() == App.instance
          && getPackageName().equals(getApplication().getPackageName())
          && getClassLoader() == IpcApp.class.getClassLoader();
      if (!ok) jobAppOk = false;
      String namespace = params.getJobNamespace();
      ranJobs.add(params.getJobId() + ":" + tag + (namespace == null ? "" : "@" + namespace));
      notifyRx();
      jobFinished(params, false);
      return false;
    }

    @Override public boolean onStopJob(JobParameters params) {
      return false;
    }
  }
}
