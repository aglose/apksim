package android.service.media;

import android.app.Service;
import android.content.Intent;
import android.media.browse.MediaBrowser.MediaItem;
import android.media.session.MediaSession;
import android.media.session.MediaSessionManager.RemoteUserInfo;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.IInterface;
import android.os.Looper;
import android.os.Process;
import android.util.Log;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** A service whose media others browse. Only this app's own browsers can reach it, in the same process. */
public abstract class MediaBrowserService extends Service {
  public static final String SERVICE_INTERFACE = "android.media.browse.MediaBrowserService";
  private static final String TAG = "MediaBrowserService";
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final List<Client> clients = new ArrayList<>();
  private MediaSession.Token session;
  private Client current;

  /** One browser's connection. Everything runs on the main thread. The browser overrides what it is told. */
  public abstract static class Client {
    private Bundle hints;
    private RemoteUserInfo user;
    private BrowserRoot root;
    protected abstract void connected(String root, MediaSession.Token session, Bundle extras);
    protected abstract void refused();
    protected abstract void children(String parentId, List<MediaItem> items, Bundle options);
    /** The options of every subscription to this parent. */
    protected abstract List<Bundle> subscriptions(String parentId);
  }
  private final class Link extends Binder implements IInterface, Port {
    Link() { attachInterface(this, SERVICE_INTERFACE); }
    @Override public IBinder asBinder() { return this; }
    @Override public void connect(Client client, String packageName, Bundle rootHints) {
      handler.post(() -> {
        client.hints = rootHints;
        client.user = new RemoteUserInfo(packageName, Process.myPid(), Process.myUid());
        current = client;
        client.root = onGetRoot(packageName, Process.myUid(), rootHints);
        current = null;
        if (client.root == null) { Log.i(TAG, "No root for client " + packageName + " from service " + MediaBrowserService.this.getClass().getName()); client.refused(); return; }
        clients.add(client);
        if (session != null) client.connected(client.root.getRootId(), session, client.root.getExtras());
      });
    }
    @Override public void disconnect(Client client) { handler.post(() -> clients.remove(client)); }
    @Override public void load(Client client, String parentId, Bundle options) { handler.post(() -> { if (clients.contains(client)) MediaBrowserService.this.load(client, parentId, options); }); }
    @Override public void item(Client client, String itemId, java.util.function.Consumer<MediaItem> done, Runnable failed) {
      handler.post(() -> {
        Result<MediaItem> result = new Result<>(itemId) {
          @Override void deliver(MediaItem item) { if (item == null) failed.run(); else done.accept(item); }
        };
        run(client, () -> onLoadItem(itemId, result));
        if (!result.settled()) throw new IllegalStateException("onLoadItem must call detach() or sendResult() before returning for id=" + itemId);
      });
    }
  }
  /** What a browser asks of the service. */
  public interface Port {
    void connect(Client client, String packageName, Bundle rootHints);
    void disconnect(Client client);
    void load(Client client, String parentId, Bundle options);
    void item(Client client, String itemId, java.util.function.Consumer<MediaItem> done, Runnable failed);
  }
  private final Link link = new Link();

  private void run(Client client, Runnable what) {
    current = client;
    try { what.run(); } finally { current = null; }
  }
  private void load(Client client, String parentId, Bundle options) {
    Result<List<MediaItem>> result = new Result<>(parentId) {
      @Override void deliver(List<MediaItem> items) { if (clients.contains(client)) client.children(parentId, items == null ? null : page(items, options), options); }
    };
    run(client, () -> { if (options == null) onLoadChildren(parentId, result); else onLoadChildren(parentId, result, options); });
    if (!result.settled()) throw new IllegalStateException("onLoadChildren must call detach() or sendResult() before returning for package=" + client.user.getPackageName() + " id=" + parentId);
  }
  private static List<MediaItem> page(List<MediaItem> all, Bundle options) {
    int page = options == null ? -1 : options.getInt("android.media.browse.extra.PAGE", -1), size = options == null ? -1 : options.getInt("android.media.browse.extra.PAGE_SIZE", -1);
    if (page == -1 && size == -1) return all;
    if (page < 0 || size < 1 || page * size >= all.size()) return List.of();
    return all.subList(page * size, Math.min(all.size(), (page + 1) * size));
  }

  @Override public void onCreate() { super.onCreate(); }
  @Override public IBinder onBind(Intent intent) { return SERVICE_INTERFACE.equals(intent.getAction()) ? link : null; }
  @Override public void dump(java.io.FileDescriptor fd, java.io.PrintWriter writer, String[] args) {}

  public abstract BrowserRoot onGetRoot(String clientPackageName, int clientUid, Bundle rootHints);
  public abstract void onLoadChildren(String parentId, Result<List<MediaItem>> result);
  public void onLoadChildren(String parentId, Result<List<MediaItem>> result, Bundle options) { onLoadChildren(parentId, result); }
  public void onLoadItem(String itemId, Result<MediaItem> result) { result.sendResult(null); }

  public void setSessionToken(MediaSession.Token token) {
    if (token == null) throw new IllegalArgumentException("Session token may not be null.");
    if (session != null) throw new IllegalStateException("The session token has already been set.");
    session = token;
    handler.post(() -> { for (Client c : new ArrayList<>(clients)) c.connected(c.root.getRootId(), token, c.root.getExtras()); });
  }
  public MediaSession.Token getSessionToken() { return session; }
  private Client now() { if (current == null) throw new IllegalStateException("This should be called inside of onGetRoot, onLoadChildren or onLoadItem methods"); return current; }
  public final Bundle getBrowserRootHints() { Bundle hints = now().hints; return hints == null ? null : new Bundle(hints); }
  public final RemoteUserInfo getCurrentBrowserInfo() { return now().user; }
  public void notifyChildrenChanged(String parentId) { notifyChildrenChanged(parentId, Bundle.EMPTY, true); }
  public void notifyChildrenChanged(String parentId, Bundle options) { if (options == null) throw new IllegalArgumentException("options cannot be null in notifyChildrenChanged"); notifyChildrenChanged(parentId, options, false); }
  private void notifyChildrenChanged(String parentId, Bundle options, boolean all) {
    if (parentId == null) throw new IllegalArgumentException("parentId cannot be null in notifyChildrenChanged");
    handler.post(() -> { for (Client c : new ArrayList<>(clients)) for (Bundle wanted : c.subscriptions(parentId)) load(c, parentId, wanted); });
  }

  /** The answer to a request, now or later. */
  public class Result<T> {
    private final Object of;
    private boolean detached, sent;
    Result(Object of) { this.of = of; }
    boolean settled() { return detached || sent; }
    void deliver(T result) {}
    public void sendResult(T result) {
      if (sent) throw new IllegalStateException("sendResult() called twice for: " + of);
      sent = true;
      if (Looper.myLooper() == Looper.getMainLooper()) deliver(result); else handler.post(() -> deliver(result));
    }
    public void detach() {
      if (detached) throw new IllegalStateException("detach() called when detach() had already been called for: " + of);
      if (sent) throw new IllegalStateException("detach() called when sendResult() had already been called for: " + of);
      detached = true;
    }
  }

  public static final class BrowserRoot {
    public static final String EXTRA_RECENT = "android.service.media.extra.RECENT", EXTRA_OFFLINE = "android.service.media.extra.OFFLINE", EXTRA_SUGGESTED = "android.service.media.extra.SUGGESTED";
    private final String id;
    private final Bundle extras;
    public BrowserRoot(String rootId, Bundle extras) { id = Objects.requireNonNullElseGet(rootId, () -> { throw new IllegalArgumentException("The root id in BrowserRoot cannot be null. Use null for BrowserRoot instead."); }); this.extras = extras; }
    public String getRootId() { return id; }
    public Bundle getExtras() { return extras; }
  }
}
