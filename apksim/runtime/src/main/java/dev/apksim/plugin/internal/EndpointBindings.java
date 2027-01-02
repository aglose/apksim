package dev.apksim.plugin.internal;

import android.os.Binder;
import dev.apksim.plugin.PortablePlugin.Endpoint;
import dev.apksim.plugin.PortablePlugin.Request;
import java.util.IdentityHashMap;
import java.util.Map;

/** Shared by the two adapters. A handler may return the same endpoint for several independent clients. */
public final class EndpointBindings implements AutoCloseable {
  private final Map<Endpoint, Integer> counts = new IdentityHashMap<>();
  private boolean closed;

  public synchronized Runnable acquire(Endpoint endpoint, Request request) {
    if (closed) throw new IllegalStateException("service plugin closed");
    Integer previous = counts.get(endpoint);
    if (previous != null && previous == 0) endpoint.onRebind(request);
    counts.put(endpoint, previous == null ? 1 : previous + 1);
    return () -> release(endpoint, request);
  }

  private synchronized void release(Endpoint endpoint, Request request) {
    if (closed) return;
    int remaining = counts.get(endpoint) - 1;
    counts.put(endpoint, remaining);
    if (remaining == 0) endpoint.onUnbind(request);
  }

  @Override public synchronized void close() {
    if (closed) return;
    closed = true;
    for (Endpoint endpoint : counts.keySet()) {
      try { endpoint.onDestroy(); }
      catch (Throwable t) { System.err.println("[apksim] service plugin onDestroy failed: " + t); }
    }
    counts.clear();
  }

  /** One per Java bind. Binders passed in transaction payloads have no service connection. */
  public abstract static class BoundBinder extends Binder {
    public final Runnable release;
    protected BoundBinder(Runnable release) { this.release = release; }
  }
}
