package dev.apksim.crossapp;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Shared DEX packaged under three distinct packages (Alpha, Beta, Gamma) to exercise cross-app launches. */
public class CrossApp extends Activity {
  private static final String ALPHA = "dev.apksim.crossalpha";
  private static final String BETA = "dev.apksim.crossbeta";
  private static final String GAMMA = "dev.apksim.crossgamma";

  private static String ping;

  public static final class Ping extends android.content.BroadcastReceiver {
    @Override public void onReceive(android.content.Context context, Intent intent) {
      ping = intent.getStringExtra("message");
    }
  }

  private boolean installed(String pkg) {
    try { return getPackageManager().getPackageInfo(pkg, 0).packageName.equals(pkg); }
    catch (android.content.pm.PackageManager.NameNotFoundException missing) { return false; }
  }

  private int flags(String pkg) {
    try { return getPackageManager().getApplicationInfo(pkg, 0).flags; }
    catch (android.content.pm.PackageManager.NameNotFoundException missing) { return 0; }
  }

  /** Whether another app is signed as this one, in each way to ask for it. */
  private String signed(String pkg) {
    android.content.pm.PackageManager pm = getPackageManager();
    try {
      int flags = android.content.pm.PackageManager.GET_SIGNATURES | android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES;
      android.content.pm.PackageInfo info = pm.getPackageInfo(pkg, flags);
      if (info.signingInfo == null) return "none";
      byte[] held = info.signingInfo.getApkContentsSigners()[0].toByteArray();
      boolean listed = false;
      for (android.content.pm.PackageInfo each : pm.getInstalledPackages(flags)) listed |= each.packageName.equals(pkg)
          && java.util.Arrays.equals(each.signatures, info.signatures) && each.signingInfo != null;
      return pm.checkSignatures(pkg, getPackageName()) + ":" + pm.hasSigningCertificate(pkg, held, 0) + ":"
          + pm.hasSigningCertificate(getPackageName(), held, 0) + ":" + java.util.Arrays.equals(held, info.signatures[0].toByteArray()) + ":" + listed;
    } catch (android.content.pm.PackageManager.NameNotFoundException hidden) { return "hidden:" + pm.checkSignatures(pkg, getPackageName()); }
  }

  private String me;
  private String nextPkg, nextTag;
  private String otherPkg, otherTag;
  private String secretPkg, secretTag;
  private TextView status;
  private String phase = "init";
  private int seq, callbacks;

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

  private static String secretTargetOf(String pkg) {
    return ALPHA.equals(pkg) ? BETA : ALPHA;
  }

  private static Button compactButton(Activity a, String text, View.OnClickListener action) {
    Button b = new Button(a);
    b.setAllCaps(false);
    b.setText(text);
    b.setTextSize(11f);
    b.setMinHeight(0);
    b.setMinimumHeight(0);
    b.setPadding(6, 6, 6, 6);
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

  private static String fmtCalling(Activity a) {
    String pkg = a.getCallingPackage();
    return pkg == null ? "none" : pkg;
  }

  private static String fmtCallingActivity(Activity a) {
    ComponentName ca = a.getCallingActivity();
    return ca == null ? "none" : ca.getPackageName() + "/" + ca.getClassName();
  }

  private static String fmtReferrer(Activity a) {
    Uri ref = a.getReferrer();
    return ref == null ? "none" : ref.toString();
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    String pkg = getPackageName();
    me = shortName(pkg);
    nextPkg = nextOf(pkg);
    nextTag = shortName(nextPkg).toUpperCase();
    otherPkg = otherOf(pkg);
    otherTag = shortName(otherPkg).toUpperCase();
    secretPkg = secretTargetOf(pkg);
    secretTag = shortName(secretPkg).toUpperCase();

    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    layout.setPadding(6, 4, 6, 4);
    status = new TextView(this);
    status.setTextSize(11f);
    status.setText(me + " ready" + (ping == null ? "" : " ping=" + ping));
    layout.addView(status);

    addRow(this, layout,
        me + " ExpNext", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(nextPkg, Worker.class.getName()))
                .putExtra("ask", me + "-exp-" + (++seq)), 51),
        me + " ImpNext", v -> startActivityForResult(
            new Intent("dev.apksim.cross.WORK_" + nextTag)
                .putExtra("ask", me + "-imp-" + (++seq)), 52));

    addRow(this, layout,
        me + " ImpOther", v -> startActivityForResult(
            new Intent("dev.apksim.cross.WORK_" + otherTag)
                .putExtra("ask", me + "-impo-" + (++seq)), 52),
        me + " Fwd", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(nextPkg, Forward.class.getName()))
                .putExtra("target", otherPkg)
                .putExtra("ask", me + "-fwd-" + (++seq)), 53));

    addRow(this, layout,
        me + " SecExp", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(secretPkg, Secret.class.getName())), 54),
        me + " SecImp", v -> startActivityForResult(
            new Intent("dev.apksim.cross.SECRET_" + secretTag), 55));

    addRow(this, layout,
        me + " BoardRes", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(nextPkg, Board.class.getName()))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra("msg", me + "-nt-" + (++seq)), 56),
        me + " Board", v -> startActivity(
            new Intent().setComponent(new ComponentName(nextPkg, Board.class.getName()))
                .putExtra("msg", me + "-st-" + (++seq))));

    addRow(this, layout,
        me + " BoardOther", v -> startActivity(
            new Intent().setComponent(new ComponentName(otherPkg, Board.class.getName()))
                .putExtra("msg", me + "-sto-" + (++seq))),
        me + " Revive", v -> startActivity(
            new Intent().setComponent(new ComponentName(otherPkg, Board.class.getName()))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra("msg", me + "-rev-" + (++seq))));

    addRow(this, layout,
        me + " FwdNew", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(nextPkg, Forward.class.getName()))
                .putExtra("target", otherPkg)
                .putExtra("newTask", true)
                .putExtra("ask", me + "-fwdnt-" + (++seq)), 57),
        me + " FwdSec", v -> startActivityForResult(
            new Intent().setComponent(new ComponentName(nextPkg, Forward.class.getName()))
                .putExtra("target", otherPkg)
                .putExtra("targetClass", Secret.class.getName())
                .putExtra("ask", me + "-fwdsec"), 58));

    addRow(this, layout, me + " Finish", v -> finish(), me + " Ping", v -> {
      status.setText("beta=" + installed(BETA) + " gamma=" + installed(GAMMA) + " flags=" + Integer.toHexString(flags(BETA))
          + " signed=" + signed(BETA) + "," + signed(GAMMA));
      sendBroadcast(new Intent("dev.apksim.cross.PING").setClassName(nextPkg, Ping.class.getName())
          .putExtra("message", me));
    });

    setContentView(layout);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    callbacks++;
    if (result == RESULT_OK && data != null) {
      String answer = data.getStringExtra("answer");
      String from = data.getStringExtra("from");
      Bundle meta = data.getBundleExtra("meta");
      String tag = meta == null ? "no-meta" : meta.getString("tag");
      byte[] raw = data.getByteArrayExtra("bytes");
      int b0 = raw != null && raw.length > 0 ? raw[0] : -1;
      status.setText(me + " got " + answer + " from=" + from + " tag=" + tag + " b0=" + b0
          + " req=" + request + " phase=" + phase + " n=" + callbacks);
    } else {
      status.setText(me + " got cancel from=none req=" + request + " phase=" + phase + " n=" + callbacks);
    }
  }

  @Override protected void onStart() { super.onStart(); phase = "started"; }
  @Override protected void onResume() { super.onResume(); phase = "resumed"; }
  @Override protected void onPause() { phase = "paused"; super.onPause(); }
  @Override protected void onStop() { phase = "stopped"; super.onStop(); }

  public static final class Worker extends Activity {
    private String me;
    private String nextPkg;
    private String otherPkg;
    private String ask;
    private String childAnswer;
    private TextView childStatus;
    private String phase = "init";

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      String pkg = getPackageName();
      me = shortName(pkg);
      nextPkg = nextOf(pkg);
      otherPkg = otherOf(pkg);
      ask = getIntent().getStringExtra("ask");
      if (ask == null) ask = "none";

      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      layout.setPadding(6, 4, 6, 4);

      TextView info = new TextView(this);
      info.setTextSize(11f);
      info.setText("worker=" + me + " calling=" + fmtCalling(this) + " ca=" + fmtCallingActivity(this)
          + " ref=" + fmtReferrer(this) + " ask=" + ask);
      layout.addView(info);

      childStatus = new TextView(this);
      childStatus.setTextSize(11f);
      childStatus.setText(me + " child=none");
      layout.addView(childStatus);

      addRow(this, layout,
          me + " Return", v -> {
            String answer = "from-" + me + ":" + ask + (childAnswer == null ? "" : "+" + childAnswer);
            Intent res = new Intent()
                .putExtra("answer", answer)
                .putExtra("from", getPackageName());
            Bundle meta = new Bundle();
            meta.putString("tag", "snap-" + me);
            res.putExtra("meta", meta);
            byte[] raw = new byte[]{1, 2, 3};
            res.putExtra("bytes", raw);
            setResult(RESULT_OK, res);
            finish();
            // Mutate result Intent, nested Bundle, byte[], and result code after finish() to verify snapshot isolation.
            res.putExtra("answer", "mutated");
            res.putExtra("from", "mutated");
            meta.putString("tag", "mutated");
            raw[0] = 99;
            setResult(RESULT_CANCELED, new Intent().putExtra("answer", "cancelled-after-finish"));
          },
          me + " Chain", v -> startActivityForResult(
              new Intent().setComponent(new ComponentName(nextPkg, Worker.class.getName()))
                  .putExtra("ask", "chain-" + me), 61));

      addRow(this, layout,
          me + " PeerBoard", v -> startActivityForResult(
              new Intent().setComponent(new ComponentName(otherPkg, Board.class.getName()))
                  .putExtra("msg", "worker-" + me), 62),
          me + " Close", v -> finish());
      setContentView(layout);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      if (result == RESULT_OK && data != null) {
        childAnswer = data.getStringExtra("answer");
        String from = data.getStringExtra("from");
        childStatus.setText(me + " child=" + childAnswer + " from=" + from + " req=" + request + " phase=" + phase);
      } else {
        childAnswer = "cancel";
        childStatus.setText(me + " child=cancel req=" + request + " phase=" + phase);
      }
    }

    @Override protected void onStart() { super.onStart(); phase = "started"; }
    @Override protected void onResume() { super.onResume(); phase = "resumed"; }
    @Override protected void onPause() { phase = "paused"; super.onPause(); }
    @Override protected void onStop() { phase = "stopped"; super.onStop(); }
  }

  public static final class Forward extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      String target = getIntent().getStringExtra("target");
      String targetClass = getIntent().getStringExtra("targetClass");
      if (targetClass == null) targetClass = Worker.class.getName();
      String ask = getIntent().getStringExtra("ask");
      Intent fwd = new Intent()
          .setComponent(new ComponentName(target, targetClass))
          .addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT)
          .putExtra("ask", ask + "->fwd");
      if (getIntent().getBooleanExtra("newTask", false)) {
        fwd.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      }
      startActivity(fwd);
      finish();
    }
  }

  public static final class Board extends Activity {
    private String me;
    private String msg;
    private int newIntents;
    private TextView info;

    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      me = shortName(getPackageName());
      msg = getIntent().getStringExtra("msg");
      if (msg == null) msg = "none";

      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      layout.setPadding(6, 4, 6, 4);

      info = new TextView(this);
      info.setTextSize(11f);
      layout.addView(info);
      refresh();

      addRow(this, layout, me + " BoardClose", v -> finish(), null, null);
      setContentView(layout);
    }

    @Override protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      setIntent(intent);
      newIntents++;
      msg = intent.getStringExtra("msg");
      if (msg == null) msg = "none";
      refresh();
    }

    private void refresh() {
      info.setText("board=" + me + " calling=" + fmtCalling(this) + " ref=" + fmtReferrer(this)
          + " msg=" + msg + " new=" + newIntents);
    }
  }

  public static final class Secret extends Activity {
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      TextView text = new TextView(this);
      text.setText("SECRET OPENED " + shortName(getPackageName()));
      setContentView(text);
    }
  }
}
