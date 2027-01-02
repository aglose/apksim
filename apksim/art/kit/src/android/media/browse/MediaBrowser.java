package android.media.browse;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.media.MediaDescription;
import android.media.session.MediaSession;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.Parcelable;
import android.service.media.MediaBrowserService;
import android.text.TextUtils;
import android.util.Log;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Browses what a MediaBrowserService offers. The services of other apps cannot be bound here, so the connection to one fails. */
public final class MediaBrowser {
  public static final String EXTRA_PAGE = "android.media.browse.extra.PAGE", EXTRA_PAGE_SIZE = "android.media.browse.extra.PAGE_SIZE";
  private static final int IDLE = 0, CONNECTING = 1, CONNECTED = 2;
  private final Context context;
  private final ComponentName service;
  private final ConnectionCallback callback;
  private final Bundle hints;
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final Map<String, List<Subscription>> subscriptions = new LinkedHashMap<>();
  private int state = IDLE;
  private Connection connection;
  private String root;
  private MediaSession.Token session;
  private Bundle extras;

  private static final class Subscription {
    final Bundle options;
    final SubscriptionCallback callback;
    Subscription(Bundle options, SubscriptionCallback callback) { this.options = options; this.callback = callback; }
  }

  public MediaBrowser(Context context, ComponentName serviceComponent, ConnectionCallback callback, Bundle rootHints) {
    if (context == null) throw new IllegalArgumentException("context must not be null");
    if (serviceComponent == null) throw new IllegalArgumentException("service component must not be null");
    if (callback == null) throw new IllegalArgumentException("connection callback must not be null");
    this.context = context;
    service = serviceComponent;
    this.callback = callback;
    hints = rootHints == null ? null : new Bundle(rootHints);
  }

  private final class Connection extends MediaBrowserService.Client implements ServiceConnection {
    MediaBrowserService.Port port;
    @Override public void onServiceConnected(ComponentName name, IBinder binder) {
      if (connection != this) return;
      if (!(binder.queryLocalInterface(MediaBrowserService.SERVICE_INTERFACE) instanceof MediaBrowserService.Port p)) { refused(); return; }
      port = p;
      p.connect(this, context.getPackageName(), hints);
    }
    @Override public void onNullBinding(ComponentName name) { refused(); }
    @Override public void onServiceDisconnected(ComponentName name) {
      if (connection != this) return;
      state = CONNECTING;
      callback.onConnectionSuspended();
    }
    @Override protected void connected(String id, MediaSession.Token token, Bundle more) {
      if (connection != this) return;
      root = id;
      session = token;
      extras = more;
      state = CONNECTED;
      callback.onConnected();
      subscriptions.forEach((parent, all) -> { for (Subscription s : all) port.load(this, parent, s.options); });
    }
    @Override protected void refused() {
      if (connection != this) return;
      close();
      callback.onConnectionFailed();
    }
    @Override protected List<Bundle> subscriptions(String parentId) {
      List<Bundle> out = new ArrayList<>();
      for (Subscription s : subscriptions.getOrDefault(parentId, List.of())) out.add(s.options);
      return out;
    }
    @Override protected void children(String parentId, List<MediaItem> items, Bundle options) {
      if (connection != this) return;
      for (Subscription s : new ArrayList<>(subscriptions.getOrDefault(parentId, List.of()))) {
        if (s.options != options) continue;
        if (items == null) { if (options == null) s.callback.onError(parentId); else s.callback.onError(parentId, options); }
        else if (options == null) s.callback.onChildrenLoaded(parentId, items);
        else s.callback.onChildrenLoaded(parentId, items, options);
      }
    }
  }

  private void close() {
    Connection c = connection;
    connection = null;
    state = IDLE;
    root = null;
    session = null;
    extras = null;
    if (c == null) return;
    if (c.port != null) c.port.disconnect(c);
    context.unbindService(c);
  }

  public void connect() {
    if (state != IDLE) throw new IllegalStateException("connect() called while neither disconnecting nor disconnected (state=" + state + ")");
    state = CONNECTING;
    handler.post(() -> {
      if (state != CONNECTING || connection != null) return;
      Connection c = connection = new Connection();
      Intent intent = new Intent(MediaBrowserService.SERVICE_INTERFACE).setComponent(service);
      boolean bound = false;
      try { bound = context.bindService(intent, c, Context.BIND_AUTO_CREATE); }
      catch (SecurityException e) { Log.e("MediaBrowser", "Failed binding to service " + service); }
      if (!bound) { connection = null; state = IDLE; callback.onConnectionFailed(); }
    });
  }
  public void disconnect() { if (state != IDLE) { state = IDLE; handler.post(this::close); } }
  public boolean isConnected() { return state == CONNECTED; }
  private void need(String what) { if (state != CONNECTED) throw new IllegalStateException(what + " while not connected (state=" + state + ")"); }
  public ComponentName getServiceComponent() { need("getServiceComponent() called"); return service; }
  public String getRoot() { need("getRoot() called"); return root; }
  public Bundle getExtras() { need("getExtras() called"); return extras; }
  public MediaSession.Token getSessionToken() { need("getSessionToken() called"); return session; }

  public void subscribe(String parentId, SubscriptionCallback callback) { add(parentId, null, callback); }
  public void subscribe(String parentId, Bundle options, SubscriptionCallback callback) { if (options == null) throw new IllegalArgumentException("options cannot be null"); add(parentId, new Bundle(options), callback); }
  private void add(String parentId, Bundle options, SubscriptionCallback callback) {
    if (TextUtils.isEmpty(parentId)) throw new IllegalArgumentException("parentId cannot be empty.");
    if (callback == null) throw new IllegalArgumentException("callback cannot be null");
    List<Subscription> all = subscriptions.computeIfAbsent(parentId, key -> new ArrayList<>());
    all.removeIf(s -> options == null && s.options == null);
    all.add(new Subscription(options, callback));
    if (state == CONNECTED) connection.port.load(connection, parentId, options);
  }
  public void unsubscribe(String parentId) { if (TextUtils.isEmpty(parentId)) throw new IllegalArgumentException("parentId cannot be empty."); subscriptions.remove(parentId); }
  public void unsubscribe(String parentId, SubscriptionCallback callback) {
    if (callback == null) throw new IllegalArgumentException("callback cannot be null");
    List<Subscription> all = subscriptions.get(parentId);
    if (all == null) return;
    all.removeIf(s -> s.callback == callback);
    if (all.isEmpty()) subscriptions.remove(parentId);
  }
  public void getItem(String mediaId, ItemCallback cb) {
    if (TextUtils.isEmpty(mediaId)) throw new IllegalArgumentException("mediaId cannot be empty.");
    if (cb == null) throw new IllegalArgumentException("cb cannot be null.");
    if (state != CONNECTED) { handler.post(() -> cb.onError(mediaId)); return; }
    connection.port.item(connection, mediaId, cb::onItemLoaded, () -> cb.onError(mediaId));
  }

  public static class ConnectionCallback {
    public void onConnected() {}
    public void onConnectionSuspended() {}
    public void onConnectionFailed() {}
  }
  public abstract static class SubscriptionCallback {
    public void onChildrenLoaded(String parentId, List<MediaItem> children) {}
    public void onChildrenLoaded(String parentId, List<MediaItem> children, Bundle options) {}
    public void onError(String parentId) {}
    public void onError(String parentId, Bundle options) {}
  }
  public abstract static class ItemCallback {
    public void onItemLoaded(MediaItem item) {}
    public void onError(String mediaId) {}
  }

  public static class MediaItem implements Parcelable {
    public static final int FLAG_BROWSABLE = 1, FLAG_PLAYABLE = 2;
    private final int flags;
    private final MediaDescription description;
    public MediaItem(MediaDescription description, int flags) {
      if (description == null) throw new IllegalArgumentException("description cannot be null");
      if (TextUtils.isEmpty(description.getMediaId())) throw new IllegalArgumentException("description must have a non-empty media id");
      this.description = description;
      this.flags = flags;
    }
    public int getFlags() { return flags; }
    public boolean isBrowsable() { return (flags & FLAG_BROWSABLE) != 0; }
    public boolean isPlayable() { return (flags & FLAG_PLAYABLE) != 0; }
    public MediaDescription getDescription() { return description; }
    public String getMediaId() { return description.getMediaId(); }
    @Override public String toString() { return "MediaItem{mFlags=" + flags + ", mDescription=" + description + '}'; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int f) { out.writeInt(flags); out.writeParcelable(description, f); }
    public static final Parcelable.Creator<MediaItem> CREATOR = new Parcelable.Creator<>() {
      @Override public MediaItem createFromParcel(Parcel in) { int flags = in.readInt(); return new MediaItem(in.readParcelable(MediaDescription.class.getClassLoader()), flags); }
      @Override public MediaItem[] newArray(int size) { return new MediaItem[size]; }
    };
  }
}
