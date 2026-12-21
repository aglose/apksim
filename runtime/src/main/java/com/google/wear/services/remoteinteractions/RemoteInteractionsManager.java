package com.google.wear.services.remoteinteractions;

import android.content.Intent;
import android.os.OutcomeReceiver;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

/**
 * Stand-in for {@code com.google.wear.services.remoteinteractions.RemoteInteractionsManager}.
 *
 * <p>Defaults to {@link #STATUS_UNAVAILABLE} and delegates to a companion transport when the
 * {@code gms-wearable} opt-in plugin is active and connected to a paired peer.
 */
public class RemoteInteractionsManager {
  public static final int STATUS_UNKNOWN = 0;
  public static final int STATUS_UNAVAILABLE = 1;
  public static final int STATUS_TEMPORARILY_UNAVAILABLE = 2;
  public static final int STATUS_AVAILABLE = 3;

  /** Bridge implemented by opt-in companion plugins (e.g. {@code gms-wearable}). */
  public interface CompanionTransport {
    int status();
    void startRemoteActivity(Intent intent, String nodeId, Executor executor, OutcomeReceiver<Void, Throwable> callback);
  }

  private record StatusListener(Executor executor, Consumer<Integer> listener) {}

  private static final RemoteInteractionsManager INSTANCE = new RemoteInteractionsManager();
  private static final List<StatusListener> LISTENERS = new ArrayList<>();
  private static volatile CompanionTransport transport;

  private RemoteInteractionsManager() {}

  public static RemoteInteractionsManager getInstance() {
    return INSTANCE;
  }

  public static void setCompanionTransport(CompanionTransport t) {
    transport = t;
    int status = t != null ? t.status() : STATUS_UNAVAILABLE;
    notifyStatus(status);
  }

  public static void notifyStatus(int status) {
    List<StatusListener> copy;
    synchronized (LISTENERS) {
      copy = new ArrayList<>(LISTENERS);
    }
    for (StatusListener l : copy) {
      l.executor.execute(() -> l.listener.accept(status));
    }
  }

  public boolean isAvailabilityStatusApiSupported() {
    return true;
  }

  public int getStatus() {
    CompanionTransport t = transport;
    return t != null ? t.status() : STATUS_UNAVAILABLE;
  }

  public void registerRemoteActivityHelperStatusListener(Executor executor, Consumer<Integer> listener) {
    if (listener == null) return;
    Executor exec = executor != null ? executor : Runnable::run;
    synchronized (LISTENERS) {
      LISTENERS.removeIf(l -> l.listener == listener);
      LISTENERS.add(new StatusListener(exec, listener));
    }
    int status = getStatus();
    exec.execute(() -> listener.accept(status));
  }

  public void unregisterRemoteActivityHelperStatusListener(Consumer<Integer> listener) {
    if (listener == null) return;
    synchronized (LISTENERS) {
      LISTENERS.removeIf(l -> l.listener == listener);
    }
  }

  public void startRemoteActivity(
      Intent intent,
      String nodeId,
      Executor executor,
      OutcomeReceiver<Void, Throwable> callback) {
    Executor exec = executor != null ? executor : Runnable::run;
    CompanionTransport t = transport;
    if (t == null || t.status() != STATUS_AVAILABLE) {
      if (callback != null) {
        exec.execute(() -> callback.onError(new IllegalStateException("RemoteInteractionsManager: companion unavailable")));
      }
      return;
    }
    t.startRemoteActivity(intent, nodeId, exec, callback);
  }

  public static void reset() {
    transport = null;
    synchronized (LISTENERS) {
      LISTENERS.clear();
    }
  }
}
