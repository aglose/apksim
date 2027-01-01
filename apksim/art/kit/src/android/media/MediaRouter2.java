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

/** Media routing on a phone with only its own speaker: one system session on one route, and nothing to transfer to. */
public final class MediaRouter2 {
  private static final String SYSTEM = "com.android.server.media/.SystemMediaRoute2Provider";
  private static MediaRouter2 instance;
  private final Context context;
  private final MediaRoute2Info speaker;
  private final RoutingController system;
  private final Map<RouteCallback, RouteDiscoveryPreference> routes = new LinkedHashMap<>();
  private RouteListingPreference listing;

  private MediaRouter2(Context context) {
    this.context = context.getApplicationContext();
    MediaRoute2Info.Builder b = new MediaRoute2Info.Builder("ROUTE_ID_BUILTIN_SPEAKER", "Phone")
        .addFeature(MediaRoute2Info.FEATURE_LIVE_AUDIO).addFeature(MediaRoute2Info.FEATURE_LIVE_VIDEO)
        .setType(MediaRoute2Info.TYPE_BUILTIN_SPEAKER).setConnectionState(MediaRoute2Info.CONNECTION_STATE_CONNECTED)
        .setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE).setVolumeMax(audio().getStreamMaxVolume(AudioManager.STREAM_MUSIC))
        .setVolume(audio().getStreamVolume(AudioManager.STREAM_MUSIC));
    b.provider = SYSTEM;
    b.system = true;
    speaker = b.build();
    system = new RoutingController();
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
    synchronized (routes) { fresh = routes.put(callback, preference) == null; }
    if (fresh && !getRoutes().isEmpty()) executor.execute(() -> callback.onRoutesUpdated(getRoutes()));
  }
  public void unregisterRouteCallback(RouteCallback callback) {
    Objects.requireNonNull(callback, "callback must not be null");
    synchronized (routes) { routes.remove(callback); }
  }
  /** The routes with a feature that some callback asked for. */
  public List<MediaRoute2Info> getRoutes() {
    synchronized (routes) {
      for (RouteDiscoveryPreference p : routes.values())
        if (!Collections.disjoint(p.getPreferredFeatures(), speaker.getFeatures())) return Collections.singletonList(speaker);
    }
    return Collections.emptyList();
  }

  // Nothing here ever transfers, starts a session or finds a device, so these have nothing to hear.
  public void registerTransferCallback(Executor executor, TransferCallback callback) { check(executor, callback); }
  public void unregisterTransferCallback(TransferCallback callback) { Objects.requireNonNull(callback, "callback must not be null"); }
  public void registerControllerCallback(Executor executor, ControllerCallback callback) { check(executor, callback); }
  public void unregisterControllerCallback(ControllerCallback callback) { Objects.requireNonNull(callback, "callback must not be null"); }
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
    if (!Objects.requireNonNull(route, "route must not be null").equals(speaker)) throw new IllegalArgumentException("route " + route.getId() + " is not known");
  }
  public void stop() {}
  public RoutingController getSystemController() { return system; }
  public RoutingController getController(String id) { return system.getId().equals(Objects.requireNonNull(id, "id must not be null")) ? system : null; }
  public List<RoutingController> getControllers() { List<RoutingController> all = new ArrayList<>(); all.add(system); return all; }
  public void setRouteVolume(MediaRoute2Info route, int volume) {
    Objects.requireNonNull(route, "route must not be null");
    if (route.equals(speaker)) system.setVolume(volume);
  }

  public class RoutingController {
    RoutingController() {}
    public String getId() { return "SYSTEM_SESSION"; }
    public Bundle getControlHints() { return null; }
    public List<MediaRoute2Info> getSelectedRoutes() { return Collections.singletonList(speaker); }
    public List<MediaRoute2Info> getSelectableRoutes() { return Collections.emptyList(); }
    public List<MediaRoute2Info> getDeselectableRoutes() { return Collections.emptyList(); }
    public List<MediaRoute2Info> getTransferableRoutes() { return Collections.emptyList(); }
    public RoutingSessionInfo getRoutingSessionInfo() {
      return new RoutingSessionInfo("SYSTEM_SESSION", SYSTEM, "", speaker.getId(), getVolume(), getVolumeMax());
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
    @Override public String toString() { return "RoutingController{ id=" + getId() + ", selectedRoutes={" + speaker + "} }"; }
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
