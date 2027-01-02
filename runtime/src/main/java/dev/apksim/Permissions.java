package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.Application;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.PermissionInfo;
import android.os.Process;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentLinkedDeque;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * Runtime permission requests. Robolectric records them and never answers, so an app waiting on one waits forever.
 * Here a request is answered the way a device would: a prompt on the Mac window, the `permission allow|deny` command,
 * an on-screen dialog (--permissions screen), or a launch policy (--permissions grant|deny). The answer reaches the app through onRequestPermissionsResult, which
 * androidx's ActivityResult APIs (RequestPermission, RequestMultiplePermissions) receive too.
 *
 * <p>An activity's request and a framework Fragment's both start the system's permission screen for a result, under a
 * name that says who asked ({@link #WHO}); the start is where one is noticed ({@link #asked}), and the answer goes back
 * under that name, as from the system. They are asked one at a time, in the order they were made.
 */
final class Permissions {
  private final Application app;
  private String policy = System.getProperty("apksim.permissions", "ask");
  private final Set<String> granted = new LinkedHashSet<>();
  private final Map<String, Set<String>> grantedByPackage = new LinkedHashMap<>();
  /** Activity.REQUEST_PERMISSIONS_WHO_PREFIX: alone for the activity's own request, then the mWho of a Fragment's. */
  private static final String WHO = "@android:requestPermissions:";
  private static final Deque<Request> ASKED = new ConcurrentLinkedDeque<>();  // not looked at yet

  private Request pending;
  private int ticket = -1;
  private android.app.AlertDialog screen;
  private String question;

  /** One request, by its activity's controller: a recreated activity (or its recreated fragment) gets the answer. */
  private static class Request {
    ActivityController<?> record;
    final Activity asker;  // for an activity with no controller (one inside an ActivityGroup)
    final String who;
    final int code;
    final String[] permissions;

    Request(Activity asker, String who, int code, String[] permissions) {
      this.record = TestActivities.controller(asker);
      this.asker = asker;
      this.who = who;
      this.code = code;
      this.permissions = permissions;
    }

    Activity activity() {
      return record != null && record.get() instanceof Activity a ? a : asker;
    }

    String packageName() {
      Activity a = activity();
      return a == null ? null : a.getPackageName();
    }

    /** What the permission screen's result does (Activity.dispatchActivityResult): an activity or a fragment gone gets none. */
    void deliver(int[] results) {
      Activity a = activity();
      if (a.isDestroyed()) return;
      Intent data = new Intent(PackageManager.ACTION_REQUEST_PERMISSIONS)
          .putExtra(PackageManager.EXTRA_REQUEST_PERMISSIONS_NAMES, permissions)
          .putExtra(PackageManager.EXTRA_REQUEST_PERMISSIONS_RESULTS, results);
      ReflectionHelpers.callInstanceMethod(Activity.class, a, "dispatchActivityResult",
          ClassParameter.from(String.class, who), ClassParameter.from(int.class, code),
          ClassParameter.from(int.class, Activity.RESULT_OK), ClassParameter.from(Intent.class, data),
          ClassParameter.from(String.class, "permissions"));
    }
  }

  /** A start for a result under the name {@code who} (Instrumentation.execStartActivity): kept if it asks for permissions. */
  static void asked(android.content.Context from, String who, Intent intent, int code) {
    if (who == null || !who.startsWith(WHO) || !(from instanceof Activity a)) return;
    String[] permissions = intent.getStringArrayExtra(PackageManager.EXTRA_REQUEST_PERMISSIONS_NAMES);
    if (permissions == null) return;
    if (!TestActivities.testRun()) {
      Request r = new Request(a, who, code, permissions);
      int token = AppProcesses.on && AppProcesses.other() ? AwayActivities.token(r.record) : 0;
      if (token == 0) ASKED.add(r);
      else askThere(token, r);
    } else if (!who.equals(WHO)) {
      // In a test run nobody answers but where no dialog would show (the activity's own: ShadowSimActivity.requestPermissions).
      int[] results = InstallState.answerWithoutDialog(a, permissions);
      if (results == null) return;
      Request r = new Request(a, who, code, permissions);
      new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> r.deliver(results));
    }
  }

  // An activity in another process (AwayActivities): the default one asks the user, or answers, for all of them.

  /** In the other process: what the default one has been asked, by number. Any thread may ask. */
  private static final java.util.Map<Integer, Request> THERE = new java.util.concurrent.ConcurrentHashMap<>();
  private static final java.util.concurrent.atomic.AtomicInteger NUMBERS = new java.util.concurrent.atomic.AtomicInteger();

  private static void askThere(int token, Request r) {
    int number = NUMBERS.incrementAndGet();
    THERE.put(number, r);
    AppProcesses.tellAway(null, AwayActivities.PERMISSIONS, token, d -> {
      d.writeInt(number);
      d.writeStringArray(r.permissions);
    });
  }

  /** In the default process, main thread. */
  static void askedBy(AwayActivity a, int number, String[] permissions) {
    ASKED.add(new Request(a, WHO, 0, permissions) {
      @Override
      void deliver(int[] results) {
        a.answerPermissions(number, results);
      }
    });
  }

  /** In the other process: the answer to NUMBER. What it grants may be told later than this. */
  static void answeredThere(Application app, int number, int[] results) {
    Request r = THERE.remove(number);
    if (r == null) return;
    for (int i = 0; i < results.length; i++) if (results[i] == PackageManager.PERMISSION_GRANTED) shadowOf(app).grantPermissions(r.permissions[i]);
    r.deliver(results);
  }

  Permissions(Application app) {
    this.app = app;
    grantedByPackage.put(app.getPackageName(), granted);
    if (policy.equals("grant")) {
      // Like `adb install -g`: InstallState granted what installing grants before Application.onCreate; these are the ones
      // `permission` lists and `permission reset` takes back.
      granted.addAll(InstallState.granted(app, true));
      granted.removeAll(InstallState.granted(app, false));
    } else if (Updates.justInstalled() || Restarts.stopped()) {
      granted.addAll(InstallState.granted(app, true));  // those an updated or stopped app kept, or its `adb install -g` gave
      granted.removeAll(InstallState.granted(app, false));
      granted.removeIf(p -> app.checkSelfPermission(p) != PackageManager.PERMISSION_GRANTED);
    }
  }

  /** Whether a request waits to be looked at, or one on screen for its answer. */
  boolean isPending() {
    return ticket >= 0 || (pending == null && !ASKED.isEmpty());
  }

  void tick() {
    if (pending == null) {
      Request r = ASKED.poll();
      if (r != null) request(r);
    } else if (question != null) {
      showPrompt();
    } else if (ticket >= 0) {
      int answer = SimWindow.askAnswer(ticket);
      if (answer >= 0 || answer == -2) {
        ticket = -1;
        if (answer >= 0) answer(answer == 0);
      }
    }
  }

  /** process-death: {@code now} is what {@code was} is rebuilt as, and gets the answers it waits for. */
  void rebuilt(ActivityController<?> was, ActivityController<?> now) {
    if (pending != null && pending.record == was) pending.record = now;
    for (Request r : ASKED) if (r.record == was) r.record = now;
    for (Request r : THERE.values()) if (r.record == was) r.record = now;
  }

  /** `restart`: the activities that asked are gone, and the next screen's requests must not queue behind theirs. */
  void clear() {
    ASKED.clear();
    THERE.clear();
    pending = null;
    dismiss();
  }

  /** A recreated requester needs a new window. A queued click on the old one must not answer another request. */
  private void showPrompt() {
    Activity owner = pending.activity();
    // Back dismisses the window before its queued OnCancel runs. Keep that dialog as the answerer.
    if (screen != null && screen.getOwnerActivity() == owner && !owner.isDestroyed() && !owner.isFinishing()) return;
    DocumentChooser.close(screen);
    screen = null;
    if (owner.isDestroyed() || owner.isFinishing()) {
      // The request belongs to the package even after its callback target goes away.
      // A control command can still decide it. Leave the queue free to present later requests after that.
      question = null;
      return;
    }
    if (!owner.isResumed()) return;
    boolean dark = owner.getResources().getConfiguration().isNightModeActive();
    screen = new android.app.AlertDialog.Builder(owner,
        dark ? android.R.style.Theme_Material_Dialog_Alert : android.R.style.Theme_Material_Light_Dialog_Alert)
        .setTitle(question)
        .setPositiveButton("Allow", (dialog, which) -> { if (dialog == screen) answer(true); })
        .setNegativeButton("Don’t allow", (dialog, which) -> { if (dialog == screen) answer(false); })
        .setOnCancelListener(dialog -> { if (dialog == screen) answer(false); })
        .create();
    screen.setOwnerActivity(owner);
    DocumentChooser.open(screen);
  }

  /** Crash teardown for one desktop package: drop queued and active prompts owned by {@code pkg}. */
  void cancelFor(String pkg) {
    if (pkg == null) return;
    ASKED.removeIf(r -> pkg.equals(r.packageName()));
    if (pending != null && pkg.equals(pending.packageName())) {
      pending = null;
      dismiss();
    }
  }

  private void dismiss() {
    question = null;
    DocumentChooser.close(screen);
    screen = null;
    if (ticket >= 0) SimWindow.dismissAsk();
    ticket = -1;
  }

  private void request(Request r) {
    List<String> needed = new ArrayList<>();
    for (String p : r.permissions) {
      if (r.activity().checkSelfPermission(p) != PackageManager.PERMISSION_GRANTED) needed.add(p);
    }
    pending = r;
    if (needed.isEmpty() || policy.equals("grant")) {
      answer(true);
    } else if (policy.equals("deny")) {
      answer(false);
    } else {
      AgentEvents.note("permission", String.join(", ", needed));
      if (policy.equals("screen")) {
        question = "Allow " + label(r.activity()) + " to " + describe(needed) + "?";
        showPrompt();
      } else if (!SimWindow.isHeadless()) {
        ticket = SimWindow.ask("Allow " + label(r.activity()) + " to " + describe(needed) + "?", String.join(", ", shortNames(needed)),
            new String[] {"Allow", "Don't allow"});
      } else {
        System.err.println("[apksim] permission request waiting: " + String.join(", ", shortNames(needed))
            + " (answer with the control command `permission allow` or `permission deny`)");
      }
    }
  }

  private void answer(boolean allow) {
    if (pending == null) return;
    dismiss();
    Request r = pending;
    Activity asker = r.activity();
    String pkg = asker.getPackageName();
    int uid = uidOf(asker);
    Set<String> tracked = grantedSet(pkg);
    String[] perms = r.permissions;
    int[] results = new int[perms.length];
    for (int i = 0; i < perms.length; i++) {
      boolean already = asker.checkSelfPermission(perms[i]) == PackageManager.PERMISSION_GRANTED;
      boolean grant = already || allow;
      if (grant) {
        grantForUid(uid, perms[i]);
        tracked.add(perms[i]);
      } else {
        denyForUid(uid, perms[i]);
      }
      results[i] = grant ? PackageManager.PERMISSION_GRANTED : PackageManager.PERMISSION_DENIED;
    }
    System.err.println("[apksim] permission " + (allow ? "allowed" : "denied") + ": " + String.join(", ", shortNames(Arrays.asList(perms))));
    pending = null;
    AppProcesses.permissionsChanged();
    r.deliver(results);
  }

  /** permission [allow|deny | grant [PKG] NAME... | revoke [PKG] NAME... | reset | policy [ask|screen|grant|deny]]: answers or changes permissions. */
  String run(String[] a) {
    String op = a.length > 1 ? a[1] : "";
    switch (op) {
      case "allow", "deny" -> {
        if (pending == null) return Answers.failed("no permission request is waiting");
        answer(op.equals("allow"));
        return "ok";
      }
      case "grant", "revoke" -> {
        if (a.length < 3) return Answers.failed("usage: permission " + op + " NAME...");
        String targetPkg = app.getPackageName();
        int targetUid = Process.myUid();
        int start = 2;
        if (DesktopIpc.active && a.length >= 4 && DesktopIpc.hasPackage(a[2])) {
          targetPkg = a[2];
          int u = DesktopIpc.uidOf(targetPkg);
          if (u >= 0) targetUid = u;
          start = 3;
        }
        Set<String> tracked = grantedSet(targetPkg);
        for (int i = start; i < a.length; i++) {
          String p = fullName(a[i]);
          if (op.equals("grant")) {
            grantForUid(targetUid, p);
            tracked.add(p);
          } else {
            denyForUid(targetUid, p);
            tracked.remove(p);
          }
        }
        if (op.equals("revoke")) SystemFeatures.permissionLost();
        AppProcesses.permissionsChanged();
        return "ok";
      }
      case "reset" -> {
        for (Map.Entry<String, Set<String>> e : grantedByPackage.entrySet()) {
          if (e.getValue().isEmpty()) continue;
          int uid = e.getKey().equals(app.getPackageName()) ? Process.myUid() : DesktopIpc.uidOf(e.getKey());
          if (uid >= 0) denyForUid(uid, e.getValue().toArray(new String[0]));
          e.getValue().clear();
        }
        SystemFeatures.permissionLost();
        AppProcesses.permissionsChanged();
        // One waiting is asked again: what it holds may have changed.
        if (pending != null) ASKED.addFirst(pending);
        pending = null;
        dismiss();
        return "ok";
      }
      case "policy" -> {
        // How the requests from now on are answered: --permissions, changed. What the app holds stays.
        if (a.length > 3 || a.length == 3 && !a[2].matches("ask|screen|grant|deny")) return Answers.failed("usage: permission policy [ask|screen|grant|deny]");
        if (a.length == 3 && !policy.equals(a[2])) {
          policy = a[2];
          // One on screen is asked again, under the new policy.
          if (pending != null) ASKED.addFirst(pending);
          pending = null;
          dismiss();
        }
        return policy;
      }
      case "", "status" -> {
        String waiting = pending == null ? "none" : String.join(", ", shortNames(Arrays.asList(pending.permissions)));
        return "waiting: " + waiting + "; granted: " + (granted.isEmpty() ? "none" : String.join(", ", shortNames(granted)));
      }
      default -> {
        return Answers.failed("usage: permission [status | allow | deny | grant NAME... | revoke NAME... | reset | policy [ask|screen|grant|deny]]");
      }
    }
  }

  private Set<String> grantedSet(String pkg) {
    return grantedByPackage.computeIfAbsent(pkg, k -> new LinkedHashSet<>());
  }

  private int uidOf(Activity asker) {
    if (DesktopIpc.active && asker != null && asker.getApplicationInfo() != null) {
      return asker.getApplicationInfo().uid;
    }
    return Process.myUid();
  }

  private void grantForUid(int uid, String... perms) {
    if (DesktopIpc.active && uid != Process.myUid()) shadowOf(app).grantPermissions(Process.myPid(), uid, perms);
    else shadowOf(app).grantPermissions(perms);
  }

  private void denyForUid(int uid, String... perms) {
    if (DesktopIpc.active && uid != Process.myUid()) shadowOf(app).denyPermissions(Process.myPid(), uid, perms);
    else shadowOf(app).denyPermissions(perms);
  }

  private String label(Activity asker) {
    if (DesktopIpc.active && asker != null && asker.getApplicationInfo() != null) {
      return String.valueOf(asker.getApplicationInfo().loadLabel(asker.getPackageManager()));
    }
    return String.valueOf(app.getApplicationInfo().loadLabel(app.getPackageManager()));
  }

  /** "use the camera", from the permission's own description where the framework has one. */
  private String describe(List<String> perms) {
    List<String> parts = new ArrayList<>();
    for (String p : perms) {
      String text = null;
      try {
        PermissionInfo info = app.getPackageManager().getPermissionInfo(p, 0);
        CharSequence label = info.loadLabel(app.getPackageManager());
        if (label != null && !label.toString().equals(p)) text = label.toString();
      } catch (PackageManager.NameNotFoundException | RuntimeException e) {
        // Not a framework permission: use its name.
      }
      if (text == null && p.equals(android.Manifest.permission.CAMERA)) text = "use the camera";
      if (text == null && p.equals(android.Manifest.permission.RECORD_AUDIO)) text = "record audio";
      String part = text != null ? text : "use " + shortName(p).toLowerCase(Locale.ROOT).replace('_', ' ');
      if (!parts.contains(part)) parts.add(part);
    }
    return String.join(" and ", parts);
  }

  private static String fullName(String name) {
    if (name.toLowerCase(Locale.ROOT).startsWith("health.")) return "android.permission.health." + name.substring(7).toUpperCase(Locale.ROOT);
    return name.contains(".") ? name : "android.permission." + name.toUpperCase(Locale.ROOT);
  }

  private static String shortName(String p) {
    return p.startsWith("android.permission.") ? p.substring("android.permission.".length()) : p;
  }

  private static List<String> shortNames(Iterable<String> perms) {
    List<String> out = new ArrayList<>();
    for (String p : perms) out.add(shortName(p));
    return out;
  }
}
