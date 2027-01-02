package dev.apksim;

import android.app.Application;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageParser;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowApplication;
import org.robolectric.shadows.ShadowBroadcastReceiver;
import org.robolectric.shadows.ShadowInstrumentation;
import org.robolectric.util.ReflectionHelpers;

/**
 * In-JVM broadcast dispatch across desktop packages, replacing Robolectric's process-wide receiver matcher when
 * {@link DesktopIpc#active} is true.
 *
 * <p>Unifies dynamic receivers (honoring {@code RECEIVER_EXPORTED}/{@code RECEIVER_NOT_EXPORTED} and API 34 default
 * non-exported rules) and manifest {@code <receiver>}s across primary and guests (honoring {@code exported}, Android 8
 * API 26 implicit broadcast restrictions, explicit component/package targeting, and two-way permissions).
 */
@SuppressWarnings("deprecation")
final class DesktopBroadcasts {
  private static final Handler MAIN = new Handler(Looper.getMainLooper());
  private static final int TYPE_COMPONENT = 0;
  private static final int TYPE_REGISTERED = 1;
  private static final int TYPE_UNREGISTERED = 2;

  private record Target(
      String receiverPkg,
      Context receiverContext,
      BroadcastReceiver dynamicReceiver,
      DesktopIpc.AppEntry manifestEntry,
      ActivityInfo manifestInfo,
      Handler scheduler,
      int priority) {}

  private static final class OrderedState {
    int code;
    String data;
    Bundle extras;
    /** The app that [extras] come from: the sender, then the last receiver. */
    String owner;
    boolean aborted;

    OrderedState(int code, String data, Bundle extras, String owner) {
      this.owner = owner;
      this.code = code;
      this.data = data;
      this.extras = extras;
    }

    /** The extras as [pkg] gets them: a copy in its own classes if another app put them there. */
    Bundle extrasFor(String pkg) {
      return DesktopBinders.copyBundle(extras, owner, pkg);
    }

    void take(BroadcastReceiver.PendingResult pr, String receiverPkg) {
      owner = receiverPkg;
      code = pr.getResultCode();
      data = pr.getResultData();
      extras = pr.getResultExtras(false);
      aborted |= pr.getAbortBroadcast();
    }
  }

  private DesktopBroadcasts() {}

  /** The sender of the device's own broadcasts, which every receiver may get, exported or not. */
  private static final String SYSTEM = "android";

  /**
   * apksim sends the device's broadcasts (the time, connectivity, battery) through the primary Application. A device
   * refuses such actions to an app, so one from there is the system's.
   */
  private static boolean fromSystem(Context caller, Intent intent) {
    String action = intent.getAction();
    Application app = RuntimeEnvironment.getApplication();
    return action != null && (caller == app || caller == app.getBaseContext())  // where the wrapper forwards to
        && (action.startsWith("android.") || action.startsWith("com.google.wear."));
  }

  static void send(Context caller, Intent intent, String receiverPermission) {
    if (intent == null) return;
    String senderPkg = fromSystem(caller, intent) ? SYSTEM : DesktopIpc.callerPackage(caller);
    int rawUid = DesktopIpc.uidOf(senderPkg);
    int senderUid = senderPkg.equals(SYSTEM) ? Process.SYSTEM_UID : rawUid >= 0 ? rawUid : Process.myUid();
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    List<Target> targets = collectTargets(senderPkg, intent, receiverPermission);
    for (Target t : targets) {
      Intent copy = prepareIntent(senderPkg, t.receiverPkg, intent, explicit);
      Handler h = t.scheduler != null ? t.scheduler : MAIN;
      h.post(() -> deliverOne(t, copy, senderUid, senderPkg, false, null));
    }
  }

  static void sendOrdered(Context caller, Intent intent, String receiverPermission, BroadcastReceiver resultReceiver,
      Handler scheduler, int initialCode, String initialData, Bundle initialExtras) {
    if (intent == null) return;
    String senderPkg = fromSystem(caller, intent) ? SYSTEM : DesktopIpc.callerPackage(caller);
    int rawUid = DesktopIpc.uidOf(senderPkg);
    int senderUid = senderPkg.equals(SYSTEM) ? Process.SYSTEM_UID : rawUid >= 0 ? rawUid : Process.myUid();
    boolean explicit = intent.getComponent() != null || intent.getPackage() != null;
    List<Target> targets = collectTargets(senderPkg, intent, receiverPermission);
    OrderedState state = new OrderedState(initialCode, initialData, initialExtras, senderPkg);
    deliverOrdered(0, targets, caller, senderPkg, senderUid, intent, explicit, resultReceiver, scheduler, state);
  }

  private static void deliverOrdered(int index, List<Target> targets, Context caller, String senderPkg, int senderUid,
      Intent intent, boolean explicit, BroadcastReceiver resultReceiver, Handler resultScheduler, OrderedState state) {
    if (state.aborted || index >= targets.size()) {
      if (resultReceiver != null) {
        Handler h = resultScheduler != null ? resultScheduler : MAIN;
        Intent copy = new Intent(intent);
        ClassLoader loader = DesktopIpc.loaderOf(senderPkg);
        if (loader != null) copy.setExtrasClassLoader(loader);
        h.post(() -> DesktopIpc.withPackage(senderPkg, () -> {
          BroadcastReceiver.PendingResult pr = new BroadcastReceiver.PendingResult(state.code, state.data, state.extrasFor(senderPkg),
              TYPE_UNREGISTERED, true, false, false, null, 0, 0, senderUid, senderPkg);
          give(resultReceiver, pr);
          Context ctx = caller != null ? caller : DesktopIpc.appOf(senderPkg);
          resultReceiver.onReceive(ctx, copy);
        }));
      }
      return;
    }
    Target t = targets.get(index);
    Intent copy = prepareIntent(senderPkg, t.receiverPkg, intent, explicit);
    Handler h = t.scheduler != null ? t.scheduler : MAIN;
    AtomicBoolean gone = new AtomicBoolean();
    Runnable next = () -> {
      if (gone.compareAndSet(false, true)) {
        deliverOrdered(index + 1, targets, caller, senderPkg, senderUid, intent, explicit, resultReceiver, resultScheduler, state);
      }
    };
    h.post(() -> {
      BroadcastReceiver.PendingResult held = null;
      try {
        held = deliverOne(t, copy, senderUid, senderPkg, true, state);
      } finally {
        if (held == null) next.run();  // also after a crash: the others still get it
      }
      if (held == null) return;
      // goAsync(): the next one waits for finish(), as long as a device would (BROADCAST_FG_TIMEOUT).
      BroadcastReceiver.PendingResult async = held;
      Shadows.shadowOf(async).getFuture().addListener(() -> MAIN.post(() -> {
        if (!gone.get()) state.take(async, t.receiverPkg);
        next.run();
      }), Runnable::run);
      MAIN.postDelayed(next, 10_000);
    });
  }

  /** Runs the receiver. Returns its result if it keeps that (goAsync), else null. */
  private static BroadcastReceiver.PendingResult deliverOne(Target t, Intent copy, int senderUid, String senderPkg,
      boolean ordered, OrderedState state) {
    BroadcastReceiver.PendingResult[] held = {null};
    DesktopIpc.withPackage(t.receiverPkg, () -> {
      BroadcastReceiver receiver;
      int type;
      if (t.dynamicReceiver != null) {
        receiver = t.dynamicReceiver;
        type = TYPE_REGISTERED;
      } else {
        receiver = instantiateManifestReceiver(t.manifestEntry, t.manifestInfo, copy);
        if (receiver == null) return;
        type = TYPE_COMPONENT;
      }
      int code = ordered ? state.code : 0;
      String data = ordered ? state.data : null;
      Bundle extras = ordered ? state.extrasFor(t.receiverPkg) : null;
      BroadcastReceiver.PendingResult pr = new BroadcastReceiver.PendingResult(code, data, extras, type, ordered, false,
          false, null, 0, 0, senderUid, senderPkg);
      AtomicBoolean abort = give(receiver, pr);
      receiver.onReceive(t.receiverContext, copy);
      if (!ordered) return;
      state.aborted = abort.get();
      if (receiver.getPendingResult() == pr) state.take(pr, t.receiverPkg);
      else held[0] = pr;
    });
    return held[0];
  }

  /** Not setPendingResult: its shadow queues an ordered result for Robolectric's own delivery, which never comes here. */
  private static AtomicBoolean give(BroadcastReceiver receiver, BroadcastReceiver.PendingResult result) {
    ReflectionHelpers.setField(BroadcastReceiver.class, receiver, "mPendingResult", result);
    // The shadow's abortBroadcast() sets only this, and it runs no receiver whose last one is set.
    AtomicBoolean abort = new AtomicBoolean();
    ReflectionHelpers.setField(ShadowBroadcastReceiver.class, Shadow.extract(receiver), "abort", abort);
    return abort;
  }

  private static BroadcastReceiver instantiateManifestReceiver(DesktopIpc.AppEntry entry, ActivityInfo info, Intent intent) {
    try {
      if (entry.factory != null) {
        return entry.factory.instantiateReceiver(entry.loader, info.name, intent);
      }
      return Class.forName(info.name, true, entry.loader).asSubclass(BroadcastReceiver.class).getDeclaredConstructor().newInstance();
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] desktop broadcast receiver " + entry.pkg + "/" + info.name + " failed: " + e);
      return null;
    }
  }

  private static Intent prepareIntent(String senderPkg, String receiverPkg, Intent intent, boolean explicit) {
    boolean sameApp = senderPkg != null && senderPkg.equals(receiverPkg);
    Intent copy = sameApp ? new Intent(intent) : DesktopBinders.copyIntent(intent, senderPkg, receiverPkg);
    if (!sameApp && explicit) {
      DesktopProviders.grantForIntent(senderPkg, receiverPkg, copy);
    }
    ClassLoader loader = DesktopIpc.loaderOf(receiverPkg);
    if (loader != null) copy.setExtrasClassLoader(loader);
    return copy;
  }

  // ---------------------------------------------------------------- matching

  private static List<Target> collectTargets(String senderPkg, Intent intent, String receiverPermission) {
    List<Target> out = new ArrayList<>();
    Application primaryApp = RuntimeEnvironment.getApplication();
    String primaryPkg = primaryApp != null ? primaryApp.getPackageName() : null;
    // Robolectric registers one receiver for each of the primary's <receiver>s, disabled ones too, before any code of
    // the app runs: the first of its class here. Section 2 has those; a later one the app registered itself.
    Set<String> primaryManifest = new HashSet<>();
    DesktopIpc.AppEntry primary = DesktopIpc.entry(primaryPkg);
    if (primary != null && primary.parsed != null && primary.parsed.receivers != null) {
      for (PackageParser.Activity recv : primary.parsed.receivers) primaryManifest.add(recv.info.name);
    }

    ComponentName comp = intent.getComponent();
    String targetPkg = comp != null ? comp.getPackageName() : intent.getPackage();
    boolean explicit = targetPkg != null;
    boolean system = SYSTEM.equals(senderPkg);

    // 1. Dynamic receivers registered across primary and guests.
    if (primaryApp != null) {
      List<ShadowApplication.Wrapper> wrappers = Shadows.shadowOf(primaryApp).getRegisteredReceivers();
      for (ShadowApplication.Wrapper w : wrappers) {
        if (w.broadcastReceiver == null) continue;
        String receiverPkg = w.context != null && w.context.getPackageName() != null
            ? w.context.getPackageName() : primaryPkg;
        if (receiverPkg == null) continue;
        String cls = w.broadcastReceiver.getClass().getName();
        if (receiverPkg.equals(primaryPkg) && primaryManifest.remove(cls)) continue;
        if (targetPkg != null && !targetPkg.equals(receiverPkg)) continue;
        if (comp != null && !comp.getClassName().equals(cls)) continue;

        boolean sameApp = system || receiverPkg.equals(senderPkg);
        DesktopIpc.AppEntry receiverEntry = DesktopIpc.entry(receiverPkg);
        if (!sameApp) {
          int targetSdk = receiverEntry != null ? receiverEntry.targetSdkVersion() : 34;
          boolean exported = (w.flags & Context.RECEIVER_EXPORTED) != 0
              || ((w.flags & Context.RECEIVER_NOT_EXPORTED) == 0 && targetSdk < 34);
          if (!exported) continue;
        }
        if (receiverPermission != null && !DesktopIpc.holdsPermission(receiverPkg, receiverPermission)) continue;
        if (!system && w.broadcastPermission != null && !DesktopIpc.holdsPermission(senderPkg, w.broadcastPermission)) continue;

        int priority = 0;
        if (comp == null) {
          if (w.intentFilter == null
              || w.intentFilter.match(intent.getAction(), intent.getType(), intent.getScheme(),
                  intent.getData(), intent.getCategories(), "apksim") < 0) {
            continue;
          }
          priority = w.intentFilter.getPriority();
        }
        Context ctx = w.context != null ? w.context : DesktopIpc.appOf(receiverPkg);
        out.add(new Target(receiverPkg, ctx, w.broadcastReceiver, null, null, w.scheduler, priority));
      }
    }

    // 2. Manifest <receiver>s across primary and every registered guest. (The device's own broadcasts say themselves
    // whether Android 8's limit holds for them: those a manifest receiver may not have are REGISTERED_ONLY.)
    if ((intent.getFlags() & Intent.FLAG_RECEIVER_REGISTERED_ONLY) != 0) {
      out.sort(Comparator.comparingInt(Target::priority).reversed());
      return out;
    }
    for (DesktopIpc.AppEntry entry : DesktopIpc.entries()) {
      if (entry.parsed == null || entry.parsed.receivers == null || entry.app == null) continue;
      String receiverPkg = entry.pkg;
      if (targetPkg != null && !targetPkg.equals(receiverPkg)) continue;
      if (receiverPermission != null && !DesktopIpc.holdsPermission(receiverPkg, receiverPermission)) continue;
      boolean sameApp = !system && receiverPkg.equals(senderPkg);
      int targetSdk = entry.targetSdkVersion();
      for (PackageParser.Activity recv : entry.parsed.receivers) {
        ActivityInfo info = recv.info;
        if (info == null || !info.enabled) continue;
        int priority = 0;
        if (comp != null) {
          if (!comp.getClassName().equals(info.name)) continue;
          if (!sameApp && !system && !info.exported) continue;
        } else {
          if (!sameApp) {
            if (!system && !info.exported) continue;
            if (!explicit && !system && targetSdk >= 26) continue;
          }
          boolean matched = false;
          int bestPriority = Integer.MIN_VALUE;
          for (PackageParser.ActivityIntentInfo filter : recv.intents) {
            if (filter.match(entry.app.getContentResolver(), intent, true, "desktop") >= 0) {
              matched = true;
              if (filter.getPriority() > bestPriority) bestPriority = filter.getPriority();
            }
          }
          if (!matched) continue;
          priority = bestPriority;
        }
        if (!system && info.permission != null && !DesktopIpc.holdsPermission(senderPkg, info.permission)) continue;
        out.add(new Target(receiverPkg, entry.app, null, entry, info, null, priority));
      }
    }

    out.sort(Comparator.comparingInt(Target::priority).reversed());
    return out;
  }

  // ---------------------------------------------------------------- teardown & clear

  /** Removes all dynamically registered receivers belonging to {@code pkg}. */
  static void teardown(String pkg) {
    if (pkg == null) return;
    List<ShadowApplication.Wrapper> registered = registeredWrappers();
    if (registered == null) return;
    synchronized (registered) {
      registered.removeIf(w -> w.context != null && pkg.equals(w.context.getPackageName()));
    }
  }

  /** Removes all guest dynamic receivers on desktop teardown. */
  static void clear() {
    String primaryPkg = DesktopIpc.primaryPackage();
    List<ShadowApplication.Wrapper> registered = registeredWrappers();
    if (registered == null) return;
    synchronized (registered) {
      registered.removeIf(w -> w.context != null && w.context.getPackageName() != null
          && !w.context.getPackageName().equals(primaryPkg));
    }
  }

  @SuppressWarnings("unchecked")
  private static List<ShadowApplication.Wrapper> registeredWrappers() {
    try {
      Object si = Shadow.extract(ShadowInstrumentation.getInstrumentation());
      if (si == null) return null;
      return ReflectionHelpers.getField(si, "registeredReceivers");
    } catch (RuntimeException e) {
      return null;
    }
  }
}
