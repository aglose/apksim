package dev.apksim;

import android.app.Application;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowApplication;

/**
 * Broadcasts across apps under `apksim os` (docs/multi-app.md phase 4).
 *
 * <p>The sender's side: a broadcast the app sends (sendBroadcast, sendOrderedBroadcast, sendBroadcastAsUser) is
 * delivered in the app as before and also handed to the system (`[apksim] system: broadcast INTENT APK`): to the app
 * it names (setPackage or setComponent), which the system starts in the background if it is not running, or with APK
 * "-" to every other app that runs. A broadcast for this app alone stays here. Actions under "android." are not handed
 * on: they are the system's own (apksim's instances each send their own time, battery and connectivity broadcasts),
 * which an app may not send on a device (protected broadcasts).
 *
 * <p>The receiver's side: `system broadcast INTENT` delivers it to this app's receivers that another app may reach, as
 * the device's BroadcastQueue picks them: a receiver registered with RECEIVER_EXPORTED, or with neither flag by an app
 * targeting below 34; a manifest receiver that is exported, and only for an explicit broadcast once the app targets 26
 * (Android 8's limit on implicit broadcasts). The sender's receiverPermission must be held by this app, and a
 * receiver's own permission (registerReceiver's broadcastPermission) by the sender, whose manifest says what it asked
 * for. Each receiver runs on its handler (the main thread unless it gave one), and getSentFromUid/getSentFromPackage
 * name the sender. An ordered broadcast reaches the other apps as a plain one: its result stays with the sender's own
 * receivers.
 */
final class RemoteBroadcasts {
  private static final String SENDER_PKG = "dev.apksim.system.senderPackage";
  private static final String SENDER_UID = "dev.apksim.system.senderUid";
  private static final String PERMISSION = "dev.apksim.system.receiverPermission";
  /** apksim's own broadcasts (a launch's, `am broadcast` in its adb shell) stay in the instance that sends them. */
  private static final ThreadLocal<Boolean> LOCAL = new ThreadLocal<>();

  /** What stands in for an app of the system's, once something needs it: told of each broadcast the app sends. */
  static volatile Consumer<Intent> systemApp;

  private RemoteBroadcasts() {}

  /** Runs R with any broadcast it sends kept in this app. */
  static void locally(Runnable r) {
    Boolean was = LOCAL.get();
    LOCAL.set(true);
    try {
      r.run();
    } finally {
      if (was == null) LOCAL.remove();
      else LOCAL.set(was);
    }
  }

  /** A broadcast this app sent: handed to the system for the other apps, if they may have it. */
  static void sent(Context context, Intent intent, String receiverPermission) {
    if (AppProcesses.on && intent != null) AppProcesses.broadcast(intent, receiverPermission, LOCAL.get() != null);
    Consumer<Intent> listener = systemApp;
    if (listener != null && intent != null) listener.accept(intent);
    if (!SystemLink.linked() || intent == null || LOCAL.get() != null) return;
    String action = intent.getAction();
    if (action != null && action.startsWith("android.")) return;
    String own = context.getPackageName();
    ComponentName c = intent.getComponent();
    String to = c != null ? c.getPackageName() : intent.getPackage();
    if (own.equals(to)) return;
    String apk = "-";
    if (to != null) {
      SystemLink.Peer p = SystemLink.peer(to);
      if (p == null) return;  // no such app: a device drops it too
      apk = p.apk();
    }
    if (to != null) RemoteProviders.grantFor(new Intent(intent), to, false);
    Intent out = new Intent(intent).putExtra(SENDER_PKG, own).putExtra(SENDER_UID, android.os.Process.myUid());
    if (receiverPermission != null) out.putExtra(PERMISSION, receiverPermission);
    try {
      SystemLink.send("broadcast " + SystemLink.encode(out) + " " + apk);
    } catch (RuntimeException e) {
      // Extras a Parcel cannot carry (a device's sendBroadcast would have thrown): the other apps get nothing.
      System.err.println("[apksim] broadcast " + action + " cannot leave the app: " + e);
    }
  }

  /** `system broadcast INTENT`: another app's broadcast, for the receivers here it may reach. */
  static String receive(Application app, String b64) {
    Intent in;
    String sender, permission;
    int senderUid;
    try {
      in = SystemLink.decode(b64);
      sender = in.getStringExtra(SENDER_PKG);
      senderUid = in.getIntExtra(SENDER_UID, -1);
      permission = in.getStringExtra(PERMISSION);
      in.removeExtra(SENDER_PKG);
      in.removeExtra(SENDER_UID);
      in.removeExtra(PERMISSION);
    } catch (RuntimeException e) {
      return Answers.failed("error: " + e);  // extras of a class this app lacks: a device's receiver would fail to unparcel them too
    }
    if (sender == null || sender.equals(app.getPackageName())) return Answers.failed("error: no sender");
    ComponentName c = in.getComponent();
    String to = c != null ? c.getPackageName() : in.getPackage();
    if (to != null && !to.equals(app.getPackageName())) return Answers.failed("error: not a broadcast for " + app.getPackageName());
    RemoteProviders.received(in);
    PackageManager pm = app.getPackageManager();
    if (permission != null && pm.checkPermission(permission, app.getPackageName()) != PackageManager.PERMISSION_GRANTED) {
      return "ok 0 (" + app.getPackageName() + " does not hold " + permission + ")";
    }
    int target = app.getApplicationInfo().targetSdkVersion;
    Map<String, Boolean> manifest = manifestReceivers(app);
    SystemLink.Peer from = SystemLink.peer(sender);
    boolean explicit = to != null;
    int n = 0;
    List<ShadowApplication.Wrapper> wrappers = Shadows.shadowOf(app).getRegisteredReceivers();
    for (ShadowApplication.Wrapper w : wrappers) {
      BroadcastReceiver r = w.broadcastReceiver;
      String cls = r.getClass().getName();
      Boolean manifestExported = manifest.get(cls);
      boolean fromManifest = manifestExported != null;
      // A manifest receiver is exported as its <receiver> says (Robolectric registers it with no flags); a runtime one
      // as registerReceiver's flags say.
      boolean exported = fromManifest ? manifestExported
          : (w.flags & Context.RECEIVER_EXPORTED) != 0 || ((w.flags & Context.RECEIVER_NOT_EXPORTED) == 0 && target < 34);
      if (!exported) continue;
      if (fromManifest && !explicit && target >= 26) continue;
      if (c != null) {
        if (!c.getClassName().equals(cls)) continue;
      } else if (w.intentFilter.match(in.getAction(), in.getType(), in.getScheme(), in.getData(), in.getCategories(), "apksim") < 0) {
        continue;
      }
      if (w.broadcastPermission != null && (from == null || !from.permissions().contains(w.broadcastPermission))) continue;
      RemoteBinders.known(new BinderLink.Caller(senderUid, 0, sender));  // getSentFromUid names it
      deliver(w, new Intent(in), senderUid, sender);
      n++;
    }
    if (AppProcesses.on) n += AppProcesses.fromPeer(in, senderUid, sender, p -> from != null && from.permissions().contains(p));
    return "ok " + n;
  }

  static void deliver(ShadowApplication.Wrapper w, Intent intent, int uid, String pkg) {
    Handler h = w.scheduler != null ? w.scheduler : new Handler(Looper.getMainLooper());
    h.post(() -> Crashes.app(() -> {
      BroadcastReceiver r = w.broadcastReceiver;
      r.setPendingResult(new BroadcastReceiver.PendingResult(0, null, null, 1 /* TYPE_REGISTERED */, false, false,
          false, null, 0, 0, uid, pkg));
      intent.setExtrasClassLoader(w.context.getClassLoader());
      r.onReceive(w.context, intent);
    }));
  }

  private static Map<String, Boolean> manifest;

  /** This app's manifest receivers (Robolectric registers them as receivers of the Application). */
  static synchronized Map<String, Boolean> manifestReceivers(Application app) {
    if (manifest != null) return manifest;
    Map<String, Boolean> names = new HashMap<>();
    try {
      PackageInfo pi = app.getPackageManager().getPackageInfo(app.getPackageName(), PackageManager.GET_RECEIVERS);
      if (pi.receivers != null) for (var r : pi.receivers) names.put(r.name, r.exported);
    } catch (PackageManager.NameNotFoundException e) {
      // None.
    }
    return manifest = names;
  }
}
