package android.media;

import android.content.Context;
import android.os.Bundle;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

/** Media routing on a phone with its built-in speaker and any connected Bluetooth headphones. */
public final class MediaRouter2 {
  private static final String SYSTEM = "com.android.server.media/.SystemMediaRoute2Provider";
  private static MediaRouter2 instance;
  private final Context context;
  private final Object routeLock = new Object();
  private final MediaRoute2Info speaker;
  private volatile MediaRoute2Info bluetooth;
  private volatile MediaRoute2Info selected;
  private final RoutingController system;
  private final Map<RouteCallback, RouteEntry> routes = new LinkedHashMap<>();
  private final Map<TransferCallback, Executor> transfers = new LinkedHashMap<>();
  private final Map<ControllerCallback, Executor> controllers = new LinkedHashMap<>();
  private RouteListingPreference listing;

  private static native String[] bluetoothRoute();

  private static final class RouteEntry {
    final Executor executor;
    final RouteDiscoveryPreference preference;
    RouteEntry(Executor executor, RouteDiscoveryPreference preference) {
      this.executor = executor;
      this.preference = preference;
    }
  }

  private MediaRouter2(Context context) {
    Context app = context.getApplicationContext();
    this.context = app != null ? app : context;
    MediaRoute2Info.Builder b = new MediaRoute2Info.Builder("ROUTE_ID_BUILTIN_SPEAKER", "Phone")
        .addFeature(MediaRoute2Info.FEATURE_LIVE_AUDIO).addFeature(MediaRoute2Info.FEATURE_LIVE_VIDEO)
        .setType(MediaRoute2Info.TYPE_BUILTIN_SPEAKER).setConnectionState(MediaRoute2Info.CONNECTION_STATE_CONNECTED)
        .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE).setVolumeMax(audio().getStreamMaxVolume(AudioManager.STREAM_MUSIC))
        .setVolume(audio().getStreamVolume(AudioManager.STREAM_MUSIC));
    b.provider = SYSTEM;
    b.system = true;
    speaker = b.build();
    String[] bt = bluetoothRoute();
    if (bt != null) {
      bluetooth = bluetoothInfo(bt[0], bt[1]);
      selected = bluetooth;
    } else {
      selected = speaker;
    }
    system = new RoutingController();
  }

  private MediaRoute2Info bluetoothInfo(String address, String name) {
    MediaRoute2Info.Builder b = new MediaRoute2Info.Builder(address, name)
        .addFeature(MediaRoute2Info.FEATURE_LIVE_AUDIO)
        .setType(MediaRoute2Info.TYPE_BLUETOOTH_A2DP).setConnectionState(MediaRoute2Info.CONNECTION_STATE_CONNECTED)
        .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE).setVolumeMax(audio().getStreamMaxVolume(AudioManager.STREAM_MUSIC))
        .setVolume(audio().getStreamVolume(AudioManager.STREAM_MUSIC));
    b.provider = SYSTEM;
    b.system = true;
    return b.build();
  }

  /** Called on the main looper when connected Bluetooth A2DP headphones change or disconnect. */
  private static void updateBluetooth(String address, String name) {
    MediaRouter2 router;
    synchronized (MediaRouter2.class) { router = instance; }
    if (router != null) router.syncBluetooth(address, name);
  }

  private void syncBluetooth(String address, String name) {
    MediaRoute2Info candidate = address == null ? null : bluetoothInfo(address, name);
    MediaRoute2Info prev, next;
    boolean routesChanged = false, moved = false;
    synchronized (routeLock) {
      prev = bluetooth;
      if (candidate == null) {
        if (prev == null) return;
        bluetooth = null;
        next = null;
        routesChanged = true;
        moved = !speaker.equals(selected);
        selected = speaker;
      } else if (prev != null && prev.getId().equals(candidate.getId()) && Objects.equals(prev.getName(), candidate.getName())) {
        next = prev;
        if (!prev.equals(selected)) {
          selected = prev;
          moved = true;
        }
      } else {
        bluetooth = next = candidate;
        routesChanged = true;
        moved = !next.equals(selected);
        selected = next;
      }
    }
    if (routesChanged) notifyRoutes(prev, next);
    if (moved) notifyControllers();
  }

  private void notifyRoutes(MediaRoute2Info prev, MediaRoute2Info next) {
    Map<RouteCallback, RouteEntry> snap;
    synchronized (routes) { snap = new LinkedHashMap<>(routes); }
    if (snap.isEmpty()) return;
    List<MediaRoute2Info> current = getRoutes();
    for (Map.Entry<RouteCallback, RouteEntry> e : snap.entrySet()) {
      RouteCallback cb = e.getKey();
      RouteEntry entry = e.getValue();
      if (!entry.preference.getPreferredFeatures().contains(MediaRoute2Info.FEATURE_LIVE_AUDIO)) continue;
      entry.executor.execute(() -> {
        synchronized (routes) { if (!routes.containsKey(cb)) return; }
        if (prev == null && next != null) cb.onRoutesAdded(Collections.singletonList(next));
        else if (prev != null && next == null) cb.onRoutesRemoved(Collections.singletonList(prev));
        else if (prev != null && next != null) {
          if (prev.getId().equals(next.getId())) cb.onRoutesChanged(Collections.singletonList(next));
          else {
            cb.onRoutesRemoved(Collections.singletonList(prev));
            cb.onRoutesAdded(Collections.singletonList(next));
          }
        }
        cb.onRoutesUpdated(current);
      });
    }
  }

  private void notifyControllers() {
    Map<ControllerCallback, Executor> snap;
    synchronized (controllers) { snap = new LinkedHashMap<>(controllers); }
    for (Map.Entry<ControllerCallback, Executor> e : snap.entrySet()) {
      ControllerCallback cb = e.getKey();
      e.getValue().execute(() -> {
        synchronized (controllers) { if (!controllers.containsKey(cb)) return; }
        cb.onControllerUpdated(system);
      });
    }
  }

  private AudioManager audio() { return context.getSystemService(AudioManager.class); }

  public static synchronized MediaRouter2 getInstance(Context context) {
    Objects.requireNonNull(context, "context must not be null");
    if (instance == null) instance = new MediaRouter2(context);
    return instance;
  }
  public static MediaRouter2 getInstance(Context context, String client, Executor executor, Runnable revoked) {
    if (client.equals(context.getPackageName())) return getInstance(context);
    throw new SecurityException("Only apps with android.permission.MEDIA_ROUTING_CONTROL or MEDIA_CONTENT_CONTROL may route " + client);
  }

  public void registerRouteCallback(Executor executor, RouteCallback callback, RouteDiscoveryPreference preference) {
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(callback, "callback must not be null");
    Objects.requireNonNull(preference, "preference must not be null");
    boolean fresh;
    synchronized (routes) { fresh = routes.put(callback, new RouteEntry(executor, preference)) == null; }
    List<MediaRoute2Info> snapshot = getRoutes();
    if (fresh && !snapshot.isEmpty()) executor.execute(() -> {
      synchronized (routes) { if (!routes.containsKey(callback)) return; }
      callback.onRoutesUpdated(snapshot);
    });
  }
  public void unregisterRouteCallback(RouteCallback callback) {
    Objects.requireNonNull(callback, "callback must not be null");
    synchronized (routes) { routes.remove(callback); }
  }
  private boolean matchesAny(MediaRoute2Info info) {
    for (RouteEntry e : routes.values())
      if (!Collections.disjoint(e.preference.getPreferredFeatures(), info.getFeatures())) return true;
    return false;
  }
  /** The routes with a feature that some callback asked for. */
  public List<MediaRoute2Info> getRoutes() {
    List<MediaRoute2Info> found = new ArrayList<>();
    MediaRoute2Info bt = bluetooth;
    synchronized (routes) {
      if (matchesAny(speaker)) found.add(speaker);
      if (bt != null && matchesAny(bt)) found.add(bt);
    }
    return found;
  }

  public void registerTransferCallback(Executor executor, TransferCallback callback) {
    check(executor, callback);
    synchronized (transfers) { transfers.put(callback, executor); }
  }
  public void unregisterTransferCallback(TransferCallback callback) {
    Objects.requireNonNull(callback, "callback must not be null");
    synchronized (transfers) { transfers.remove(callback); }
  }
  public void registerControllerCallback(Executor executor, ControllerCallback callback) {
    check(executor, callback);
    synchronized (controllers) { controllers.put(callback, executor); }
  }
  public void unregisterControllerCallback(ControllerCallback callback) {
    Objects.requireNonNull(callback, "callback must not be null");
    synchronized (controllers) { controllers.remove(callback); }
  }
  public void registerRouteListingPreferenceUpdatedCallback(Executor executor, Consumer<RouteListingPreference> callback) { check(executor, callback); }
  public void unregisterRouteListingPreferenceUpdatedCallback(Consumer<RouteListingPreference> callback) { Objects.requireNonNull(callback, "callback must not be null"); }
  public void setOnGetControllerHintsListener(OnGetControllerHintsListener listener) {}
  private static void check(Executor executor, Object callback) {
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(callback, "callback must not be null");
  }

  public ScanToken requestScan(ScanRequest request) { return new ScanToken(); }
  public void cancelScanRequest(ScanToken token) {
    if (token.done) throw new IllegalArgumentException("The token has been already cancelled");
    token.done = true;
  }
  public void setRouteListingPreference(RouteListingPreference preference) { listing = preference; }
  public RouteListingPreference getRouteListingPreference() { return listing; }
  public boolean showSystemOutputSwitcher() { return false; }

  public void transferTo(MediaRoute2Info route) {
    Objects.requireNonNull(route, "route must not be null");
    synchronized (routeLock) {
      MediaRoute2Info bt = bluetooth;
      MediaRoute2Info target = route.equals(speaker) ? speaker : (bt != null && route.equals(bt) ? bt : null);
      if (target == null) throw new IllegalArgumentException("route " + route.getId() + " is not known");
      if (target.equals(selected)) return;
      selected = target;
    }
    Map<TransferCallback, Executor> snap;
    synchronized (transfers) { snap = new LinkedHashMap<>(transfers); }
    for (Map.Entry<TransferCallback, Executor> e : snap.entrySet()) {
      TransferCallback cb = e.getKey();
      e.getValue().execute(() -> {
        synchronized (transfers) { if (!transfers.containsKey(cb)) return; }
        cb.onTransfer(system, system);
      });
    }
    notifyControllers();
  }
  public void stop() {}
  public RoutingController getSystemController() { return system; }
  public RoutingController getController(String id) { return system.getId().equals(Objects.requireNonNull(id, "id must not be null")) ? system : null; }
  public List<RoutingController> getControllers() { List<RoutingController> all = new ArrayList<>(); all.add(system); return all; }
  public void setRouteVolume(MediaRoute2Info route, int volume) {
    Objects.requireNonNull(route, "route must not be null");
    if (route.equals(speaker) || route.equals(bluetooth)) system.setVolume(volume);
  }

  public class RoutingController {
    RoutingController() {}
    public String getId() { return "SYSTEM_SESSION"; }
    public Bundle getControlHints() { return null; }
    public List<MediaRoute2Info> getSelectedRoutes() { return Collections.singletonList(selected); }
    public List<MediaRoute2Info> getSelectableRoutes() { return Collections.emptyList(); }
    public List<MediaRoute2Info> getDeselectableRoutes() { return Collections.emptyList(); }
    public List<MediaRoute2Info> getTransferableRoutes() {
      synchronized (routeLock) {
        if (bluetooth == null) return Collections.emptyList();
        return Collections.singletonList(selected.equals(bluetooth) ? speaker : bluetooth);
      }
    }
    public RoutingSessionInfo getRoutingSessionInfo() {
      MediaRoute2Info sel, other;
      synchronized (routeLock) {
        sel = selected;
        other = bluetooth == null ? null : (sel.equals(bluetooth) ? speaker : bluetooth);
      }
      RoutingSessionInfo.Builder b = new RoutingSessionInfo.Builder("SYSTEM_SESSION", "")
          .addSelectedRoute(sel.getId()).from(SYSTEM)
          .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE)
          .setVolumeMax(getVolumeMax()).setVolume(getVolume());
      if (other != null) b.addTransferableRoute(other.getId());
      return b.build();
    }
    public boolean wasTransferInitiatedBySelf() { return false; }
    public int getVolumeHandling() { return MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE; }
    public int getVolume() { return audio().getStreamVolume(AudioManager.STREAM_MUSIC); }
    public int getVolumeMax() { return audio().getStreamMaxVolume(AudioManager.STREAM_MUSIC); }
    public void setVolume(int volume) {
      if (volume < 0 || volume > getVolumeMax()) return;
      audio().setStreamVolume(AudioManager.STREAM_MUSIC, volume, 0);
    }
    public boolean isReleased() { return false; }
    public void release() {} // the system session stays
    public void selectRoute(MediaRoute2Info route) { throw new IllegalArgumentException("Ignoring selecting a non-selectable route=" + route); }
    public void deselectRoute(MediaRoute2Info route) { throw new IllegalArgumentException("Ignoring deselecting a non-deselectable route=" + route); }
    @Override public String toString() { return "RoutingController{ id=" + getId() + ", selectedRoutes={" + selected + "} }"; }
  }
  public static final class ScanToken { private boolean done; ScanToken() {} }
  public static final class ScanRequest {
    private final boolean off;
    private ScanRequest(boolean off) { this.off = off; }
    public boolean isScreenOffScan() { return off; }
    public static final class Builder {
      private boolean off;
      public Builder setScreenOffScan(boolean off) { this.off = off; return this; }
      public ScanRequest build() { return new ScanRequest(off); }
    }
  }
  public abstract static class RouteCallback {
    @Deprecated public void onRoutesAdded(List<MediaRoute2Info> routes) {}
    @Deprecated public void onRoutesRemoved(List<MediaRoute2Info> routes) {}
    @Deprecated public void onRoutesChanged(List<MediaRoute2Info> routes) {}
    public void onRoutesUpdated(List<MediaRoute2Info> routes) {}
  }
  public abstract static class TransferCallback {
    public void onTransfer(RoutingController old, RoutingController current) {}
    public void onTransferFailure(MediaRoute2Info route) {}
    public void onStop(RoutingController controller) {}
  }
  public abstract static class ControllerCallback { public void onControllerUpdated(RoutingController controller) {} }
  public interface OnGetControllerHintsListener { Bundle onGetControllerHints(MediaRoute2Info route); }
}
