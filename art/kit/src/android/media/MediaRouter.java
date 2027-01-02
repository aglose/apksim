package android.media;

import android.content.Context;
import android.graphics.drawable.Drawable;
import android.view.Display;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.CopyOnWriteArrayList;

/** The first media router: the phone's own speaker, connected Bluetooth headphones, and the routes the app makes itself. */
public class MediaRouter {
  public static final int CALLBACK_FLAG_PERFORM_ACTIVE_SCAN = 1, CALLBACK_FLAG_UNFILTERED_EVENTS = 2,
      ROUTE_TYPE_LIVE_AUDIO = 1, ROUTE_TYPE_LIVE_VIDEO = 2, ROUTE_TYPE_USER = 8388608;
  private static volatile List<RouteInfo> routes;
  private static final List<RouteCategory> CATEGORIES = new ArrayList<>();
  private static final List<Registration> CALLBACKS = new CopyOnWriteArrayList<>();
  private static RouteCategory system;
  private static volatile RouteInfo speaker, bluetooth, selected;
  private static Context app;

  private static native String bluetoothRoute();

  private static final class Registration {
    final MediaRouter router;
    final Callback callback;
    int types, flags;
    volatile boolean active = true;
    Registration(MediaRouter router, Callback callback) { this.router = router; this.callback = callback; }
    boolean wants(int routeTypes) { return active && ((types & routeTypes) != 0 || (flags & CALLBACK_FLAG_UNFILTERED_EVENTS) != 0); }
    boolean wants(RouteInfo route) { return wants(route.types); }
  }

  // One set of routes for the app, whatever context a router came from.
  MediaRouter(Context context) {
    synchronized (MediaRouter.class) {
      if (routes != null) return;
      app = context;
      routes = new CopyOnWriteArrayList<>();
      system = new RouteCategory("System", ROUTE_TYPE_LIVE_AUDIO | ROUTE_TYPE_LIVE_VIDEO, false);
      CATEGORIES.add(system);
      speaker = new RouteInfo(system, ROUTE_TYPE_LIVE_AUDIO | ROUTE_TYPE_LIVE_VIDEO, RouteInfo.DEVICE_TYPE_SPEAKER);
      speaker.name = "Phone";
      routes.add(speaker);
      String bt = bluetoothRoute();
      if (bt != null) {
        bluetooth = makeBluetooth(bt);
        routes.add(bluetooth);
        selected = bluetooth;
      } else {
        selected = speaker;
      }
    }
  }

  private static RouteInfo makeBluetooth(String name) {
    RouteInfo info = new RouteInfo(system, ROUTE_TYPE_LIVE_AUDIO, RouteInfo.DEVICE_TYPE_BLUETOOTH);
    info.name = name;
    info.description = "Bluetooth audio";
    return info;
  }

  /** Called on the main looper when connected Bluetooth A2DP headphones change or disconnect. */
  private static void updateBluetooth(String name) {
    synchronized (MediaRouter.class) {
      if (routes == null) return;
    }
    if (name == null) {
      RouteInfo gone = bluetooth;
      if (gone == null) return;
      bluetooth = null;
      routes.remove(gone);
      if (selected == gone) select(ROUTE_TYPE_LIVE_AUDIO, speaker);
      for (Registration r : CALLBACKS) if (r.wants(gone)) r.callback.onRouteRemoved(r.router, gone);
      return;
    }
    if (bluetooth == null) {
      bluetooth = makeBluetooth(name);
      routes.add(bluetooth);
      for (Registration r : CALLBACKS) if (r.wants(bluetooth)) r.callback.onRouteAdded(r.router, bluetooth);
    } else if (!name.equals(bluetooth.name)) {
      bluetooth.name = name;
      for (Registration r : CALLBACKS) if (r.wants(bluetooth)) r.callback.onRouteChanged(r.router, bluetooth);
    }
    if ((selected.types & ROUTE_TYPE_LIVE_AUDIO) != 0) select(ROUTE_TYPE_LIVE_AUDIO, bluetooth);
  }

  static AudioManager audio() { return app.getSystemService(AudioManager.class); }

  public RouteInfo getDefaultRoute() { return speaker; }
  public RouteInfo getSelectedRoute(int types) {
    RouteInfo s = selected;
    if (s.types != 0 && (s.types & types) != 0) return s;
    if (types == ROUTE_TYPE_USER) return null;
    RouteInfo bt = bluetooth;
    return bt != null && (types & ROUTE_TYPE_LIVE_AUDIO) != 0 ? bt : speaker;
  }
  public int getRouteCount() { return routes.size(); }
  public RouteInfo getRouteAt(int index) { return routes.get(index); }
  public int getCategoryCount() { return CATEGORIES.size(); }
  public RouteCategory getCategoryAt(int index) { return CATEGORIES.get(index); }

  public void addCallback(int types, Callback callback) { addCallback(types, callback, 0); }
  public void addCallback(int types, Callback callback, int flags) {
    Registration r = null;
    for (Registration known : CALLBACKS) if (known.router == this && known.callback == callback) r = known;
    if (r == null) CALLBACKS.add(r = new Registration(this, callback));
    r.types |= types;
    r.flags |= flags;
  }
  public void removeCallback(Callback callback) {
    CALLBACKS.removeIf(r -> {
      if (r.router == this && r.callback == callback) { r.active = false; return true; }
      return false;
    });
  }

  public void selectRoute(int types, RouteInfo route) {
    if (route == null) throw new IllegalArgumentException("Route cannot be null.");
    select(types, route);
  }

  private static void select(int types, RouteInfo route) {
    if (route == selected || (route.types & types) == 0) return;
    RouteInfo before = selected;
    selected = route;
    int unselected = types & before.types;
    int picked = types & route.types;
    for (Registration r : CALLBACKS) if (unselected != 0 ? r.wants(unselected) : r.wants(before)) r.callback.onRouteUnselected(r.router, unselected, before);
    for (Registration r : CALLBACKS) if (r.wants(picked)) r.callback.onRouteSelected(r.router, picked, route);
  }

  public RouteCategory createRouteCategory(CharSequence name, boolean groupable) { return new RouteCategory(name, ROUTE_TYPE_USER, groupable); }
  public RouteCategory createRouteCategory(int name, boolean groupable) { return createRouteCategory(app.getText(name), groupable); }
  public UserRouteInfo createUserRoute(RouteCategory category) { return new UserRouteInfo(category); }

  public void addUserRoute(UserRouteInfo info) {
    if (!CATEGORIES.contains(info.category)) CATEGORIES.add(info.category);
    routes.add(info);
    if (info.category.isGroupable()) {
      RouteGroup group = new RouteGroup(info.category);
      group.members.add(info);
      info.group = group;
      routes.set(routes.size() - 1, group);
      for (Registration r : CALLBACKS) if (r.wants(group)) r.callback.onRouteAdded(r.router, group);
      for (Registration r : CALLBACKS) if (r.wants(group)) r.callback.onRouteGrouped(r.router, info, group, 0);
      return;
    }
    for (Registration r : CALLBACKS) if (r.wants(info)) r.callback.onRouteAdded(r.router, info);
  }
  public void removeUserRoute(UserRouteInfo info) { remove(info.group != null ? info.group : info); }
  public void clearUserRoutes() { for (RouteInfo r : new ArrayList<>(routes)) if (r instanceof UserRouteInfo || r instanceof RouteGroup) remove(r); }
  private void remove(RouteInfo info) {
    if (!routes.remove(info)) return;
    boolean last = true;
    for (RouteInfo r : routes) if (r.category == info.category) last = false;
    if (last) CATEGORIES.remove(info.category);
    if (info == selected) select(ROUTE_TYPE_LIVE_AUDIO | ROUTE_TYPE_LIVE_VIDEO | ROUTE_TYPE_USER, bluetooth != null ? bluetooth : speaker);
    for (Registration r : CALLBACKS) if (r.wants(info)) r.callback.onRouteRemoved(r.router, info);
  }

  static void changed(RouteInfo info) {
    if (routes.contains(info)) for (Registration r : CALLBACKS) if (r.wants(info)) r.callback.onRouteChanged(r.router, info);
  }

  public static class RouteInfo {
    public static final int DEVICE_TYPE_BLUETOOTH = 3, DEVICE_TYPE_SPEAKER = 2, DEVICE_TYPE_TV = 1,
        DEVICE_TYPE_UNKNOWN = 0, PLAYBACK_TYPE_LOCAL = 0, PLAYBACK_TYPE_REMOTE = 1, PLAYBACK_VOLUME_FIXED = 0,
        PLAYBACK_VOLUME_VARIABLE = 1;
    final RouteCategory category;
    final int types;
    final int deviceType;
    CharSequence name, status, description;
    RouteGroup group;
    Drawable icon;
    int playback = PLAYBACK_TYPE_LOCAL, stream = AudioManager.STREAM_MUSIC, handling = PLAYBACK_VOLUME_VARIABLE, volume = 15, volumeMax = 15;
    private Object tag;

    RouteInfo(RouteCategory category) { this(category, category.types, DEVICE_TYPE_UNKNOWN); }
    RouteInfo(RouteCategory category, int types, int deviceType) {
      this.category = category;
      this.types = types;
      this.deviceType = deviceType;
    }

    public CharSequence getName() { return name; }
    public CharSequence getName(Context context) { return name; }
    public CharSequence getDescription() { return description; }
    public CharSequence getStatus() { return status; }
    public int getSupportedTypes() { return types; }
    public int getDeviceType() { return deviceType; }
    public RouteGroup getGroup() { return group; }
    public RouteCategory getCategory() { return category; }
    public Drawable getIconDrawable() { return icon; }
    public Display getPresentationDisplay() { return null; }
    public int getPlaybackType() { return playback; }
    public int getPlaybackStream() { return stream; }
    public int getVolumeHandling() { return handling; }
    public int getVolume() { return playback == PLAYBACK_TYPE_LOCAL ? audio().getStreamVolume(stream) : volume; }
    public int getVolumeMax() { return playback == PLAYBACK_TYPE_LOCAL ? audio().getStreamMaxVolume(stream) : volumeMax; }
    public void requestSetVolume(int volume) { if (playback == PLAYBACK_TYPE_LOCAL) audio().setStreamVolume(stream, volume, 0); }
    public void requestUpdateVolume(int direction) {
      if (playback == PLAYBACK_TYPE_LOCAL) audio().setStreamVolume(stream, Math.max(0, Math.min(getVolumeMax(), getVolume() + direction)), 0);
    }
    public boolean isEnabled() { return true; }
    public boolean isConnecting() { return false; }
    public void setTag(Object tag) { this.tag = tag; changed(this); }
    public Object getTag() { return tag; }
    @Override public String toString() {
      return getClass().getSimpleName() + "{ name=" + name + ", description=" + description + ", status=" + status + ", category=" + category
          + ", supportedTypes=" + types(types) + ", presentationDisplay=null }";
    }
  }

  static String types(int types) {
    String out = "";
    if ((types & ROUTE_TYPE_LIVE_AUDIO) != 0) out += "ROUTE_TYPE_LIVE_AUDIO ";
    if ((types & ROUTE_TYPE_LIVE_VIDEO) != 0) out += "ROUTE_TYPE_LIVE_VIDEO ";
    if ((types & ROUTE_TYPE_USER) != 0) out += "ROUTE_TYPE_USER ";
    return out;
  }

  public static class UserRouteInfo extends RouteInfo {
    private RemoteControlClient client;
    private VolumeCallback asked;
    UserRouteInfo(RouteCategory category) {
      super(category);
      playback = PLAYBACK_TYPE_REMOTE;
      handling = PLAYBACK_VOLUME_FIXED;
    }
    public void setName(CharSequence name) { this.name = name; changed(this); }
    public void setName(int name) { setName(app.getText(name)); }
    public void setDescription(CharSequence description) { this.description = description; changed(this); }
    public void setStatus(CharSequence status) {
      if (Objects.equals(status, this.status)) return;
      this.status = status;
      changed(this);
    }
    public void setRemoteControlClient(RemoteControlClient client) { this.client = client; }
    public RemoteControlClient getRemoteControlClient() { return client; }
    public void setIconDrawable(Drawable icon) { this.icon = icon; }
    public void setIconResource(int icon) { setIconDrawable(app.getDrawable(icon)); }
    public void setVolumeCallback(VolumeCallback callback) { asked = callback; }
    public void setPlaybackType(int type) { playback = type; changed(this); }
    public void setVolumeHandling(int handling) { this.handling = handling; changed(this); }
    public void setVolume(int volume) {
      volume = Math.max(0, Math.min(volume, getVolumeMax()));
      if (this.volume == volume) return;
      this.volume = volume;
      if (routes.contains(this)) for (Registration r : CALLBACKS) if (r.wants(this)) r.callback.onRouteVolumeChanged(r.router, this);
    }
    public void setVolumeMax(int max) { volumeMax = max; changed(this); }
    public void setPlaybackStream(int stream) { this.stream = stream; changed(this); }
    @Override public void requestSetVolume(int volume) { if (handling == PLAYBACK_VOLUME_VARIABLE && asked != null) asked.onVolumeSetRequest(this, volume); }
    @Override public void requestUpdateVolume(int direction) { if (handling == PLAYBACK_VOLUME_VARIABLE && asked != null) asked.onVolumeUpdateRequest(this, direction); }
  }

  public static class RouteGroup extends RouteInfo {
    final List<RouteInfo> members = new ArrayList<>();
    RouteGroup(RouteCategory category) { super(category); playback = PLAYBACK_TYPE_REMOTE; }
    @Override public CharSequence getName() {
      StringBuilder out = new StringBuilder();
      for (RouteInfo r : members) out.append(out.length() > 0 ? ", " : "").append(r.name);
      return out;
    }
    @Override public CharSequence getName(Context context) { return getName(); }
    public void addRoute(RouteInfo route) { addRoute(route, members.size()); }
    public void addRoute(RouteInfo route, int at) {
      if (route.group != null) throw new IllegalStateException("Route " + route + " is already part of a group.");
      if (route.category != category) throw new IllegalArgumentException("Route cannot be added to a group with a different category. (Route category=" + route.category + " group category=" + category + ")");
      members.add(at, route);
      route.group = this;
      for (Registration r : CALLBACKS) if (r.wants(this)) r.callback.onRouteGrouped(r.router, route, this, at);
    }
    public void removeRoute(RouteInfo route) {
      if (route.group != this) throw new IllegalArgumentException("Route " + route + " is not a member of this group.");
      members.remove(route);
      route.group = null;
      for (Registration r : CALLBACKS) if (r.wants(this)) r.callback.onRouteUngrouped(r.router, route, this);
    }
    public void removeRoute(int index) { removeRoute(members.get(index)); }
    public int getRouteCount() { return members.size(); }
    public RouteInfo getRouteAt(int index) { return members.get(index); }
    public void setIconDrawable(Drawable icon) { this.icon = icon; }
    public void setIconResource(int icon) { setIconDrawable(app.getDrawable(icon)); }
    @Override public void requestSetVolume(int volume) { for (RouteInfo r : members) r.requestSetVolume(volume); }
    @Override public void requestUpdateVolume(int direction) { for (RouteInfo r : members) r.requestUpdateVolume(direction); }
    @Override public String toString() { return super.toString() + members; }
  }

  public static class RouteCategory {
    final int types;
    private final CharSequence name;
    private final boolean groupable;
    RouteCategory(CharSequence name, int types, boolean groupable) { this.name = name; this.types = types; this.groupable = groupable; }
    public CharSequence getName() { return name; }
    public CharSequence getName(Context context) { return name; }
    public List<RouteInfo> getRoutes(List<RouteInfo> out) {
      if (out == null) out = new ArrayList<>(); else out.clear();
      for (RouteInfo r : routes) if (r.category == this) out.add(r);
      return out;
    }
    public int getSupportedTypes() { return types; }
    public boolean isGroupable() { return groupable; }
    @Override public String toString() { return "RouteCategory{ name=" + name + " types=" + types(types) + " groupable=" + groupable + " }"; }
  }

  public abstract static class Callback {
    public abstract void onRouteSelected(MediaRouter router, int type, RouteInfo info);
    public abstract void onRouteUnselected(MediaRouter router, int type, RouteInfo info);
    public abstract void onRouteAdded(MediaRouter router, RouteInfo info);
    public abstract void onRouteRemoved(MediaRouter router, RouteInfo info);
    public abstract void onRouteChanged(MediaRouter router, RouteInfo info);
    public abstract void onRouteGrouped(MediaRouter router, RouteInfo info, RouteGroup group, int index);
    public abstract void onRouteUngrouped(MediaRouter router, RouteInfo info, RouteGroup group);
    public abstract void onRouteVolumeChanged(MediaRouter router, RouteInfo info);
    public void onRoutePresentationDisplayChanged(MediaRouter router, RouteInfo info) {}
  }

  public static class SimpleCallback extends Callback {
    @Override public void onRouteSelected(MediaRouter router, int type, RouteInfo info) {}
    @Override public void onRouteUnselected(MediaRouter router, int type, RouteInfo info) {}
    @Override public void onRouteAdded(MediaRouter router, RouteInfo info) {}
    @Override public void onRouteRemoved(MediaRouter router, RouteInfo info) {}
    @Override public void onRouteChanged(MediaRouter router, RouteInfo info) {}
    @Override public void onRouteGrouped(MediaRouter router, RouteInfo info, RouteGroup group, int index) {}
    @Override public void onRouteUngrouped(MediaRouter router, RouteInfo info, RouteGroup group) {}
    @Override public void onRouteVolumeChanged(MediaRouter router, RouteInfo info) {}
  }

  public abstract static class VolumeCallback {
    public abstract void onVolumeUpdateRequest(RouteInfo info, int direction);
    public abstract void onVolumeSetRequest(RouteInfo info, int volume);
  }
}
