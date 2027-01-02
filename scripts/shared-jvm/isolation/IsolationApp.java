package dev.apksim.isoalpha;

import android.Manifest;
import android.app.Activity;
import android.app.Service;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import dev.apksim.isoshared.Shared;
import java.util.Arrays;

/**
 * Compiled separately into dev.apksim.isoalpha, dev.apksim.isobeta, and dev.apksim.isogamma
 * so each APK has distinct class names for unambiguous stack/ClassLoader crash attribution.
 */
public class IsolationApp extends Activity {
  private static final String ALPHA = "dev.apksim.isoalpha";
  private static final String BETA = "dev.apksim.isobeta";
  private static final String GAMMA = "dev.apksim.isogamma";
  private static final int TX_CHECK_CALLER = IBinder.FIRST_CALL_TRANSACTION + 1;
  private static final Handler MAIN = new Handler(Looper.getMainLooper());

  private String me;
  private TextView uidStatus, eventStatus;
  private CrashView crashView;
  private int ping, binderDied, svcDisconn, jobSched;
  private String bindInfo = "none";
  private String actRes = "none";
  private ServiceConnection betaConn;
  private int generation;
  private String ordered = "none";

  /** Registered with the Application, not the activity: it has to outlive a restart of the activities. */
  private static int airplane;
  static int zones;
  private static boolean listening;

  private static String shortName(String pkg) {
    if (ALPHA.equals(pkg)) return "alpha";
    if (BETA.equals(pkg)) return "beta";
    if (GAMMA.equals(pkg)) return "gamma";
    return pkg.substring(pkg.lastIndexOf('.') + 1);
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

  private void updateEvents() {
    eventStatus.setText(me + " ping=" + ping + " bind=" + bindInfo
        + " died=" + binderDied + " disc=" + svcDisconn + " res=" + actRes + " job=" + jobSched);
  }

  private void updateUidStatus() {
    int uid = getApplicationInfo().uid;
    PackageManager pm = getPackageManager();
    String[] pkgs = pm.getPackagesForUid(uid);
    String name = pm.getNameForUid(uid);
    boolean net = checkSelfPermission(Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED;
    boolean vib = checkSelfPermission(Manifest.permission.VIBRATE) == PackageManager.PERMISSION_GRANTED;
    boolean cam = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED;
    boolean selfCall = checkCallingPermission(Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED;
    uidStatus.setText(me + " ready uid=" + uid + " op=" + getOpPackageName()
        + " name=" + name + " pkgs=" + Arrays.toString(pkgs)
        + " net=" + net + " vib=" + vib + " cam=" + cam + " sc=" + selfCall
        + " gen=" + generation + " own=" + (getApplication().getClassLoader() == getClass().getClassLoader())
        + " night=" + ((getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
            == Configuration.UI_MODE_NIGHT_YES) + " air=" + airplane + " tz=" + zones + " ord=" + ordered);
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    me = shortName(getPackageName());
    if (saved != null) generation = saved.getInt("gen") + 1;
    if (!listening) {
      listening = true;
      getApplicationContext().registerReceiver(new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
          airplane++;
        }
      }, new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED), Context.RECEIVER_NOT_EXPORTED);
      getApplicationContext().registerReceiver(new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
          PendingResult result = goAsync();
          MAIN.postDelayed(() -> {
            result.setResultData(result.getResultData() + "+" + shortName(c.getPackageName()));
            result.finish();
          }, 50);
        }
      }, new IntentFilter("dev.apksim.iso.ORDERED"), Context.RECEIVER_EXPORTED);
      IntentFilter stop = new IntentFilter("dev.apksim.iso.STOP");
      stop.setPriority(me.equals("beta") ? 10 : 0);
      getApplicationContext().registerReceiver(new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
          setResultData("by-" + shortName(c.getPackageName()));
          if (shortName(c.getPackageName()).equals("beta")) abortBroadcast();
        }
      }, stop, Context.RECEIVER_EXPORTED);
    }

    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    layout.setPadding(6, 4, 6, 4);

    uidStatus = new TextView(this);
    uidStatus.setTextSize(10f);
    layout.addView(uidStatus);
    updateUidStatus();

    eventStatus = new TextView(this);
    eventStatus.setTextSize(10f);
    layout.addView(eventStatus);
    updateEvents();

    crashView = new CrashView(this, me);
    layout.addView(crashView, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 8));

    addRow(this, layout,
        me + " Ping", v -> {
          ping++;
          updateEvents();
        },
        me + " BindBeta", v -> doBindBeta());

    addRow(this, layout,
        me + " OpenBeta", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(BETA, BETA + ".IsolationApp$GuestScreen")), 71),
        me + " ReviveBeta", v -> startActivity(
            new Intent().setComponent(new ComponentName(BETA, BETA + ".IsolationApp"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)));

    addRow(this, layout,
        me + " SchedJob", v -> {
          JobScheduler js = getSystemService(JobScheduler.class);
          js.schedule(new JobInfo.Builder(201, new ComponentName(this, IsoJobService.class))
              .setRequiresCharging(true).build());
          jobSched = js.getAllPendingJobs().size();
          updateEvents();
        },
        me + " CrashMain", v -> {
          throw new RuntimeException(me + " main boom");
        });

    addRow(this, layout,
        me + " CrashDraw", v -> {
          crashView.crashNextDraw = true;
          crashView.invalidate();
        },
        me + " CrashBg", v -> new Thread(() -> {
          throw new RuntimeException(me + " bg boom");
        }, me + "-bg-crash").start());

    addRow(this, layout, me + " CheckUid", v -> updateUidStatus(), me + " Recreate", v -> recreate());

    // From a plain message, so nothing says whose it is but the stack, whose top frame is a class every app has.
    addRow(this, layout, me + " CrashShared", v -> MAIN.post(() -> Shared.fail(me + " shared boom")),
        me + " SecretTwice", v -> {
          Intent secret = new Intent().setComponent(new ComponentName(BETA, BETA + ".IsolationApp$SecretScreen"));
          startActivity(secret);
          startActivity(secret);
        });

    addRow(this, layout, me + " Ordered", v -> sendOrdered("dev.apksim.iso.ORDERED"),
        me + " Aborted", v -> sendOrdered("dev.apksim.iso.STOP"));

    // Nothing in this one's stack is one app's alone.
    addRow(this, layout, me + " CrashLibrary", v -> MAIN.post(new Shared()), null, null);

    setContentView(layout);
  }

  private void sendOrdered(String action) {
    sendOrderedBroadcast(new Intent(action), null, new BroadcastReceiver() {
      @Override public void onReceive(Context c, Intent i) {
        ordered = getResultData();
        updateUidStatus();
      }
    }, null, RESULT_OK, "start", null);
  }

  @Override protected void onSaveInstanceState(Bundle out) {
    super.onSaveInstanceState(out);
    out.putInt("gen", generation);
  }

  private void doBindBeta() {
    betaConn = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder service) {
        try {
          service.linkToDeath(() -> MAIN.post(() -> {
            binderDied++;
            updateEvents();
          }), 0);
        } catch (RemoteException ignored) { }
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
          service.transact(TX_CHECK_CALLER, data, reply, 0);
          bindInfo = reply.readString();
        } catch (RemoteException e) {
          bindInfo = "err:" + e;
        } finally {
          data.recycle();
          reply.recycle();
        }
        updateEvents();
      }

      @Override public void onServiceDisconnected(ComponentName name) {
        svcDisconn++;
        updateEvents();
      }
    };
    bindService(new Intent().setComponent(new ComponentName(BETA, BETA + ".IsolationApp$UidService")),
        betaConn, Context.BIND_AUTO_CREATE);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    actRes = (result == RESULT_CANCELED ? "cancel" : "res" + result) + ":" + request;
    updateEvents();
  }

  static final class CrashView extends View {
    private final String me;
    volatile boolean crashNextDraw;

    CrashView(Context c, String me) {
      super(c);
      this.me = me;
    }

    @Override protected void onDraw(Canvas canvas) {
      super.onDraw(canvas);
      if (crashNextDraw) throw new RuntimeException(me + " draw boom");
    }
  }

  public static final class GuestScreen extends Activity {
    private static GuestScreen first;
    private static int made;
    private TextView state;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      if (saved == null) {
        first = this;
        made = 0;
      }
      String me = shortName(getPackageName());
      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      layout.setPadding(6, 4, 6, 4);
      TextView tv = state = new TextView(this);
      tv.setTextSize(10f);
      tv.setText("guestScreen=" + me + " calling=" + getCallingPackage() + " made=" + ++made);
      layout.addView(tv);
      layout.addView(compactButton(this, me + " GuestClose", v -> finish()));
      addRow(this, layout, me + " GuestRecreate", v -> recreate(), me + " GuestCloseFirst", v -> {
        first.setResult(9);
        first.finish();
      });
      layout.addView(compactButton(this, me + " GuestAskFirst", v -> first.startActivityForResult(new Intent(this, GuestAnswer.class), 5)));
      setContentView(layout);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      state.append(" asked=" + result + ":" + request + ":" + (data == null ? null : data.getAction()));
    }
  }

  public static final class GuestAnswer extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      setResult(8, new Intent(getCallingPackage()));
      finish();
    }
  }

  /** Gamma's launcher: hands over to its private main screen before the desktop is there, and goes. */
  public static final class Splash extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      startActivity(new Intent(this, IsolationApp.class));
      finish();
    }
  }

  public static final class ZoneReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
      zones++;
    }
  }

  public static final class SecretScreen extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      TextView tv = new TextView(this);
      tv.setText("secret screen");
      setContentView(tv);
    }
  }

  public static final class UidService extends Service {
    private final Binder binder = new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
        if (code == TX_CHECK_CALLER) {
          int cUid = Binder.getCallingUid();
          boolean cNet = checkCallingPermission(Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED;
          boolean cVib = checkCallingPermission(Manifest.permission.VIBRATE) == PackageManager.PERMISSION_GRANTED;
          boolean cCam = checkCallingPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED;
          reply.writeString("cUid=" + cUid + ":net=" + cNet + ":vib=" + cVib + ":cam=" + cCam);
          return true;
        }
        return false;
      }
    };

    @Override public IBinder onBind(Intent intent) {
      return binder;
    }
  }

  public static final class IsoJobService extends JobService {
    @Override public boolean onStartJob(JobParameters params) {
      jobFinished(params, false);
      return false;
    }

    @Override public boolean onStopJob(JobParameters params) {
      return false;
    }
  }
}
