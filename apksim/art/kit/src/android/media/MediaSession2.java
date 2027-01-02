package android.media;

import android.app.PendingIntent;
import android.content.Context;
import android.os.Bundle;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.Executor;

/** A local session on a device with no external media controllers. */
public class MediaSession2 implements AutoCloseable {
  private static final Set<String> open = new HashSet<>();
  private final String id;
  private final Session2Token token;
  private boolean active, closed;

  private MediaSession2(Builder b) {
    id = b.id;
    token = new Session2Token(b.pkg, b.extras);
    synchronized (open) {
      if (!open.add(id)) throw new IllegalStateException("Session ID already in use: " + id);
    }
  }
  @Override public synchronized void close() {
    if (closed) return;
    closed = true;
    active = false;
    synchronized (open) { open.remove(id); }
  }
  public String getId() { return id; }
  public Session2Token getToken() { return token; }
  public synchronized boolean isPlaybackActive() { return active; }
  public synchronized void setPlaybackActive(boolean active) { if (!closed) this.active = active; }
  public List<ControllerInfo> getConnectedControllers() { return Collections.emptyList(); }
  public void broadcastSessionCommand(Session2Command command, Bundle args) {
    if (command == null) throw new IllegalArgumentException("Missing command");
  }
  public static final class ControllerInfo { private ControllerInfo() {} }
  public abstract static class SessionCallback {}

  public static final class Builder {
    private final String pkg;
    private String id = "";
    private Bundle extras = Bundle.EMPTY;

    public Builder(Context context) {
      if (context == null) throw new IllegalArgumentException("Missing context");
      pkg = context.getPackageName();
    }
    public Builder setId(String id) {
      if (id == null) throw new IllegalArgumentException("Missing session ID");
      this.id = id;
      return this;
    }
    public Builder setExtras(Bundle extras) { this.extras = new Bundle(extras); return this; }
    // No controller to launch the activity or issue a command.
    public Builder setSessionActivity(PendingIntent activity) { return this; }
    public Builder setSessionCallback(Executor executor, SessionCallback callback) { return this; }
    public MediaSession2 build() { return new MediaSession2(this); }
  }
}
