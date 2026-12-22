package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.IBinder;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Queue;
import java.util.Set;
import java.util.function.Consumer;

/**
 * The app's {@code WearableListenerService}s for {@link WearablePilot}: found by the event's action and URI in the
 * manifest, bound when there is one for them, and let go when none has come for a while, so that the service is created
 * and destroyed as on a device. Everything runs on the pilot's delivery thread.
 */
final class WearableServices {
  private static final String ACTION_BIND_LISTENER = "com.google.android.gms.wearable.BIND_LISTENER";
  /** How long a service stays bound after its last event (a guess: not measured). */
  private static final long IDLE_MS = 10_000;

  private static final class Bound implements ServiceConnection {
    final ComponentName name;
    final Queue<Consumer<IBinder>> waiting = new ArrayDeque<>();
    IBinder binder;
    long lastUse;

    Bound(ComponentName name) {
      this.name = name;
    }

    void drain() {
      if (binder == null) return;
      for (Consumer<IBinder> call; (call = waiting.poll()) != null; ) call.accept(binder);
    }

    @Override
    public void onServiceConnected(ComponentName component, IBinder service) {
      binder = service;
      drain();
    }

    @Override
    public void onServiceDisconnected(ComponentName component) {
      binder = null;
    }

    @Override
    public void onNullBinding(ComponentName component) {
      System.err.println("[wearable-pilot] " + name.getShortClassName() + ".onBind returned null: its events are lost");
      waiting.clear();
    }
  }

  private final WearablePilot pilot;
  private final Map<ComponentName, Bound> bound = new HashMap<>();
  private Application app;

  WearableServices(WearablePilot pilot) {
    this.pilot = pilot;
  }

  /** The app the services are of: a test run's next test has a new one, with none of its services running. */
  void of(Application app) {
    this.app = app;
    bound.clear();
  }

  /** The app's services for an event. */
  Set<ComponentName> matching(String action, Uri uri) {
    Set<ComponentName> names = new LinkedHashSet<>();
    Intent intent = new Intent(action, uri).setPackage(app.getPackageName());
    for (ResolveInfo found : app.getPackageManager().queryIntentServices(intent, 0)) {
      names.add(new ComponentName(found.serviceInfo.packageName, found.serviceInfo.name));
    }
    return names;
  }

  /** Those with the old filter, which are told of nodes coming and going. */
  Set<ComponentName> ofNodes() {
    return matching(ACTION_BIND_LISTENER, null);
  }

  /** Makes {@code call} with the service's binder, after those made before it. */
  void call(ComponentName name, Consumer<IBinder> call) {
    Bound service = bound.get(name);
    if (service == null) {
      service = new Bound(name);
      Intent intent = new Intent(ACTION_BIND_LISTENER).setComponent(name);
      if (!app.bindService(intent, Context.BIND_AUTO_CREATE, pilot::onDeliveryThread, service)) {
        System.err.println("[wearable-pilot] could not bind " + name.flattenToShortString());
        return;
      }
      bound.put(name, service);
    }
    service.waiting.add(call);
    service.drain();
    used(service);
  }

  private void used(Bound service) {
    service.lastUse = System.nanoTime();
    pilot.later(IDLE_MS, () -> releaseIfIdle(service));
  }

  private void releaseIfIdle(Bound service) {
    if (bound.get(service.name) != service) return;
    if (System.nanoTime() - service.lastUse < IDLE_MS * 1_000_000 || !service.waiting.isEmpty()) return;
    if (pilot.requests().answering()) {
      used(service);
      return;
    }
    bound.remove(service.name);
    app.unbindService(service);
  }
}
